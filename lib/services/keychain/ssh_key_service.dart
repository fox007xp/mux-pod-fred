import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' as crypto;
import 'package:dartssh2/dartssh2.dart';
import 'package:pointycastle/export.dart' as pc;

import '../../l10n/app_localizations.dart';

/// SSH 密钥对的数据类
class SshKeyPair {
  final String type; // 'ed25519' | 'rsa-2048' | 'rsa-3072' | 'rsa-4096'
  final Uint8List privateKeyBytes;
  final Uint8List publicKeyBytes;
  final String fingerprint;
  final String privatePem;
  final String publicKeyString; // authorized_keys形式

  const SshKeyPair({
    required this.type,
    required this.privateKeyBytes,
    required this.publicKeyBytes,
    required this.fingerprint,
    required this.privatePem,
    required this.publicKeyString,
  });
}

/// SSH 密钥服务
class SshKeyService {
  /// 生成 Ed25519 密钥对
  Future<SshKeyPair> generateEd25519({String? comment}) async {
    final algorithm = crypto.Ed25519();
    final keyPair = await algorithm.newKeyPair();

    final privateKeyBytes = Uint8List.fromList(
      await keyPair.extractPrivateKeyBytes(),
    );
    final publicKey = await keyPair.extractPublicKey();
    final publicKeyBytes = Uint8List.fromList(publicKey.bytes);

    final fingerprint = calculateFingerprint('ssh-ed25519', publicKeyBytes);
    final privatePem = _buildEd25519Pem(
      privateKeyBytes,
      publicKeyBytes,
      comment ?? '',
    );
    final publicKeyString = toAuthorizedKeys(
      'ssh-ed25519',
      publicKeyBytes,
      comment ?? '',
    );

    return SshKeyPair(
      type: 'ed25519',
      privateKeyBytes: privateKeyBytes,
      publicKeyBytes: publicKeyBytes,
      fingerprint: fingerprint,
      privatePem: privatePem,
      publicKeyString: publicKeyString,
    );
  }

  /// 生成 RSA 密钥对
  Future<SshKeyPair> generateRsa({required int bits, String? comment}) async {
    assert(bits == 2048 || bits == 3072 || bits == 4096);

    // 种子取自 OS 的 CSPRNG（Random.secure = getrandom(2)）。
    // 旧实现用 DateTime.now().millisecondsSinceEpoch % 256 的同一个值重复 32 字节
    // 作为种子，同一毫秒内生成两次就会产出相同的密钥，
    // 存在该缺陷（在容器等时钟粒度较粗的环境中实际发生过）。
    final secureRandom = pc.FortunaRandom();
    final seedSource = List<int>.generate(
      32,
      (_) => Random.secure().nextInt(256),
    );
    secureRandom.seed(pc.KeyParameter(Uint8List.fromList(seedSource)));

    final keyGen = pc.RSAKeyGenerator()
      ..init(
        pc.ParametersWithRandom(
          pc.RSAKeyGeneratorParameters(BigInt.parse('65537'), bits, 64),
          secureRandom,
        ),
      );

    final pair = keyGen.generateKeyPair();
    final publicKey = pair.publicKey;
    final privateKey = pair.privateKey;

    final publicKeyBlob = _buildRsaPublicKeyBlob(publicKey);
    final fingerprint = calculateFingerprint('ssh-rsa', publicKeyBlob);
    final privatePem = _buildRsaPem(privateKey, publicKey, comment ?? '');
    final publicKeyString = toAuthorizedKeys(
      'ssh-rsa',
      publicKeyBlob,
      comment ?? '',
    );

    return SshKeyPair(
      type: 'rsa-$bits',
      privateKeyBytes: _rsaPrivateKeyToBytes(privateKey),
      publicKeyBytes: publicKeyBlob,
      fingerprint: fingerprint,
      privatePem: privatePem,
      publicKeyString: publicKeyString,
    );
  }

  /// 从 PEM 字符串解析密钥
  ///
  /// [l10n] 可选。为 null 时回退到英文（兼容测试）。
  Future<SshKeyPair> parseFromPem(
    String pemContent, {
    String? passphrase,
    AppLocalizations? l10n,
  }) async {
    final keyPairs = SSHKeyPair.fromPem(pemContent, passphrase);
    if (keyPairs.isEmpty) {
      throw FormatException(
        l10n?.keyMgmtInvalidPemOrWrongPassphrase ??
            'Invalid PEM format or wrong passphrase',
      );
    }

    final keyPair = keyPairs.first;
    final type = keyPair.type;

    // 获取公钥 Blob（dartssh2 的 encode 返回完整的 SSH 公钥 Blob）
    final publicKeyBlob = keyPair.toPublicKey().encode();
    // 直接从 Blob 计算指纹（不再重新包装）
    final fingerprint = calculateFingerprintFromBlob(publicKeyBlob);

    String keyType;
    if (type == 'ssh-ed25519') {
      keyType = 'ed25519';
    } else if (type == 'ssh-rsa') {
      // RSA 的位数从公钥推测
      keyType = 'rsa-4096'; // 默认值
    } else {
      keyType = type;
    }

    return SshKeyPair(
      type: keyType,
      privateKeyBytes: Uint8List(0), // 解析时不需要私钥字节
      publicKeyBytes: publicKeyBlob,
      fingerprint: fingerprint,
      privatePem: pemContent,
      publicKeyString: '$type ${base64Encode(publicKeyBlob)}',
    );
  }

  /// 判断密钥是否被口令加密
  bool isEncrypted(String pemContent) {
    return SSHKeyPair.isEncryptedPem(pemContent);
  }

  /// 计算公钥指纹（SHA256）
  String calculateFingerprint(String keyType, Uint8List publicKeyBytes) {
    // 构建 SSH 公钥 Blob
    final blob = _buildPublicKeyBlob(keyType, publicKeyBytes);
    return calculateFingerprintFromBlob(blob);
  }

  /// 直接从 SSH 公钥 Blob 计算指纹
  String calculateFingerprintFromBlob(Uint8List blob) {
    final hash = sha256.convert(blob);
    final encoded = base64Encode(hash.bytes);
    // 去掉填充的 =
    return 'SHA256:${encoded.replaceAll('=', '')}';
  }

  /// 把公钥转换为 authorized_keys 格式
  String toAuthorizedKeys(
    String keyType,
    Uint8List publicKeyBytes,
    String comment,
  ) {
    final blob = _buildPublicKeyBlob(keyType, publicKeyBytes);
    final encoded = base64Encode(blob);
    return comment.isEmpty ? '$keyType $encoded' : '$keyType $encoded $comment';
  }

  // ===== Private Helper Methods =====

  Uint8List _buildPublicKeyBlob(String keyType, Uint8List publicKeyBytes) {
    if (keyType == 'ssh-ed25519') {
      // Ed25519 的公钥为 32 字节
      final typeBytes = utf8.encode(keyType);
      final buffer = BytesBuilder();
      buffer.add(_encodeUint32(typeBytes.length));
      buffer.add(typeBytes);
      buffer.add(_encodeUint32(publicKeyBytes.length));
      buffer.add(publicKeyBytes);
      return buffer.toBytes();
    } else if (keyType == 'ssh-rsa') {
      // RSA 的 publicKeyBytes 已是 Blob 格式
      return publicKeyBytes;
    }
    return publicKeyBytes;
  }

  Uint8List _buildRsaPublicKeyBlob(pc.RSAPublicKey publicKey) {
    final buffer = BytesBuilder();
    final typeBytes = utf8.encode('ssh-rsa');
    buffer.add(_encodeUint32(typeBytes.length));
    buffer.add(typeBytes);

    // e (public exponent)
    final eBytes = _encodeMpInt(publicKey.publicExponent!);
    buffer.add(eBytes);

    // n (modulus)
    final nBytes = _encodeMpInt(publicKey.modulus!);
    buffer.add(nBytes);

    return buffer.toBytes();
  }

  Uint8List _encodeMpInt(BigInt value) {
    var bytes = _bigIntToBytes(value);
    // 首位比特为 1 时补一个 0x00
    if (bytes.isNotEmpty && (bytes[0] & 0x80) != 0) {
      bytes = Uint8List.fromList([0, ...bytes]);
    }
    final buffer = BytesBuilder();
    buffer.add(_encodeUint32(bytes.length));
    buffer.add(bytes);
    return buffer.toBytes();
  }

  Uint8List _bigIntToBytes(BigInt value) {
    var hex = value.toRadixString(16);
    if (hex.length % 2 != 0) {
      hex = '0$hex';
    }
    final bytes = <int>[];
    for (var i = 0; i < hex.length; i += 2) {
      bytes.add(int.parse(hex.substring(i, i + 2), radix: 16));
    }
    return Uint8List.fromList(bytes);
  }

  Uint8List _encodeUint32(int value) {
    return Uint8List.fromList([
      (value >> 24) & 0xff,
      (value >> 16) & 0xff,
      (value >> 8) & 0xff,
      value & 0xff,
    ]);
  }

  Uint8List _rsaPrivateKeyToBytes(pc.RSAPrivateKey privateKey) {
    // 为简化起见，返回 modulus 的字节表示
    return _bigIntToBytes(privateKey.modulus!);
  }

  String _buildEd25519Pem(
    Uint8List privateKey,
    Uint8List publicKey,
    String comment,
  ) {
    // 构建 OpenSSH 格式的 Ed25519 私钥 PEM
    // 为简化起见，返回 dartssh2 可读取的格式
    final buffer = BytesBuilder();

    // AUTH_MAGIC
    buffer.add(utf8.encode('openssh-key-v1'));
    buffer.addByte(0);

    // ciphername: none
    buffer.add(_encodeString('none'));
    // kdfname: none
    buffer.add(_encodeString('none'));
    // kdfoptions: empty
    buffer.add(_encodeUint32(0));
    // number of keys: 1
    buffer.add(_encodeUint32(1));

    // public key blob
    final pubBlob = _buildPublicKeyBlob('ssh-ed25519', publicKey);
    buffer.add(_encodeUint32(pubBlob.length));
    buffer.add(pubBlob);

    // private key section
    final privateSection = BytesBuilder();
    // checkint (random, same twice)
    // OpenSSH 规范规定 checkint 是随机数。旧实现取自墙上时钟
    // （DateTime.now），属于与 Issue #68 相同的随机数缺陷模式。
    // 从 OS 的 CSPRNG 取 32bit 值（nextInt(2^32) 返回 0..2^32-1）。
    final checkInt = Random.secure().nextInt(0x100000000);
    privateSection.add(_encodeUint32(checkInt));
    privateSection.add(_encodeUint32(checkInt));
    // keytype
    privateSection.add(_encodeString('ssh-ed25519'));
    // public key
    privateSection.add(_encodeUint32(publicKey.length));
    privateSection.add(publicKey);
    // private key (64 bytes: 32 private + 32 public)
    final fullPrivate = Uint8List.fromList([...privateKey, ...publicKey]);
    privateSection.add(_encodeUint32(fullPrivate.length));
    privateSection.add(fullPrivate);
    // comment
    privateSection.add(_encodeString(comment));
    // padding
    var padding = 1;
    while (privateSection.length % 8 != 0) {
      privateSection.addByte(padding++);
    }

    final privBytes = privateSection.toBytes();
    buffer.add(_encodeUint32(privBytes.length));
    buffer.add(privBytes);

    final encoded = base64Encode(buffer.toBytes());
    final lines = <String>[];
    for (var i = 0; i < encoded.length; i += 70) {
      lines.add(
        encoded.substring(i, i + 70 > encoded.length ? encoded.length : i + 70),
      );
    }

    return '-----BEGIN OPENSSH PRIVATE KEY-----\n${lines.join('\n')}\n-----END OPENSSH PRIVATE KEY-----\n';
  }

  String _buildRsaPem(
    pc.RSAPrivateKey privateKey,
    pc.RSAPublicKey publicKey,
    String comment,
  ) {
    // 以 PKCS#1 格式输出 RSA 私钥（手工编码 ASN.1 DER）
    final derBytes = _encodeRsaPrivateKeyDer(privateKey, publicKey);

    final encoded = base64Encode(derBytes);
    final lines = <String>[];
    for (var i = 0; i < encoded.length; i += 64) {
      lines.add(
        encoded.substring(i, i + 64 > encoded.length ? encoded.length : i + 64),
      );
    }

    return '-----BEGIN RSA PRIVATE KEY-----\n${lines.join('\n')}\n-----END RSA PRIVATE KEY-----\n';
  }

  Uint8List _encodeRsaPrivateKeyDer(
    pc.RSAPrivateKey privateKey,
    pc.RSAPublicKey publicKey,
  ) {
    // PKCS#1 RSAPrivateKey structure:
    // RSAPrivateKey ::= SEQUENCE {
    //   version           Version,
    //   modulus           INTEGER,  -- n
    //   publicExponent    INTEGER,  -- e
    //   privateExponent   INTEGER,  -- d
    //   prime1            INTEGER,  -- p
    //   prime2            INTEGER,  -- q
    //   exponent1         INTEGER,  -- d mod (p-1)
    //   exponent2         INTEGER,  -- d mod (q-1)
    //   coefficient       INTEGER,  -- (inverse of q) mod p
    // }
    final integers = [
      BigInt.zero, // version
      privateKey.modulus!,
      publicKey.publicExponent!,
      privateKey.privateExponent!,
      privateKey.p!,
      privateKey.q!,
      privateKey.privateExponent! % (privateKey.p! - BigInt.one),
      privateKey.privateExponent! % (privateKey.q! - BigInt.one),
      privateKey.q!.modInverse(privateKey.p!),
    ];

    final encodedIntegers = integers.map(_encodeAsn1Integer).toList();
    final contentLength = encodedIntegers.fold<int>(
      0,
      (sum, e) => sum + e.length,
    );

    final buffer = BytesBuilder();
    // SEQUENCE tag
    buffer.addByte(0x30);
    // Length
    buffer.add(_encodeAsn1Length(contentLength));
    // Contents
    for (final encoded in encodedIntegers) {
      buffer.add(encoded);
    }

    return buffer.toBytes();
  }

  Uint8List _encodeAsn1Integer(BigInt value) {
    final buffer = BytesBuilder();
    // INTEGER tag
    buffer.addByte(0x02);

    var bytes = _bigIntToBytes(value);
    // 首位比特为 1 时，为符号位补一个 0x00
    if (bytes.isNotEmpty && (bytes[0] & 0x80) != 0) {
      bytes = Uint8List.fromList([0, ...bytes]);
    }
    // 为 0 时使用 1 字节的 0
    if (bytes.isEmpty) {
      bytes = Uint8List.fromList([0]);
    }

    buffer.add(_encodeAsn1Length(bytes.length));
    buffer.add(bytes);

    return buffer.toBytes();
  }

  Uint8List _encodeAsn1Length(int length) {
    if (length < 128) {
      return Uint8List.fromList([length]);
    } else if (length < 256) {
      return Uint8List.fromList([0x81, length]);
    } else if (length < 65536) {
      return Uint8List.fromList([0x82, (length >> 8) & 0xff, length & 0xff]);
    } else {
      return Uint8List.fromList([
        0x83,
        (length >> 16) & 0xff,
        (length >> 8) & 0xff,
        length & 0xff,
      ]);
    }
  }

  Uint8List _encodeString(String value) {
    final bytes = utf8.encode(value);
    final buffer = BytesBuilder();
    buffer.add(_encodeUint32(bytes.length));
    buffer.add(bytes);
    return buffer.toBytes();
  }
}
