import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 注册字体许可证的服务类
class LicenseService {
  static bool _initialized = false;

  /// 注册字体许可证（只执行一次）
  static void registerLicenses() {
    if (_initialized) return;
    _initialized = true;

    LicenseRegistry.addLicense(() async* {
      final hackgenLicense = await rootBundle.loadString(
        'assets/fonts/HackGenConsole-LICENSE.txt',
      );
      yield LicenseEntryWithLineBreaks(['HackGen Console'], hackgenLicense);

      final udevLicense = await rootBundle.loadString(
        'assets/fonts/UDEVGothicNF-LICENSE.txt',
      );
      yield LicenseEntryWithLineBreaks(['UDEV Gothic NF'], udevLicense);

      // 内置打包的 Google Fonts 许可证（避免运行时网络下载字体）
      const googleFonts = <String, String>{
        'JetBrains Mono': 'JetBrainsMono',
        'Space Grotesk': 'SpaceGrotesk',
        'Fira Code': 'FiraCode',
        'Source Code Pro': 'SourceCodePro',
        'Roboto Mono': 'RobotoMono',
        'Ubuntu Mono': 'UbuntuMono',
        'Inconsolata': 'Inconsolata',
      };
      for (final entry in googleFonts.entries) {
        final text = await rootBundle.loadString(
          'assets/google_fonts/${entry.value}-LICENSE.txt',
        );
        yield LicenseEntryWithLineBreaks([entry.key], text);
      }
    });
  }
}
