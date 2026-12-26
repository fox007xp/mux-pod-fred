import 'package:flutter/painting.dart';
import 'package:google_fonts/google_fonts.dart';

/// 终端等宽字体样式
///
/// 统一获取 Google Fonts 等宽字体和捆绑的多语言字体。
class TerminalFontStyles {
  TerminalFontStyles._();

  /// 捆绑多语言字体的 fontFamily 名称
  static const List<String> _bundledFontFamilies = [
    'HackGen Console',
    'UDEV Gothic NF',
  ];

  /// 字体回退列表（用于特殊符号、emoji）
  /// 回退到支持 Nerd Fonts 或符号的字体
  static const List<String> _fontFamilyFallback = [
    'Noto Sans Symbols 2',
    'Noto Color Emoji',
    'Symbols Nerd Font',
    'Noto Sans Symbols',
  ];

  /// 支持的字体家族列表
  static const List<String> supportedFontFamilies = [
    'JetBrains Mono',
    'Fira Code',
    'Source Code Pro',
    'Roboto Mono',
    'Ubuntu Mono',
    'Inconsolata',
    'HackGen Console',
    'UDEV Gothic NF',
  ];

  /// 默认字体家族
  static const String defaultFontFamily = 'JetBrains Mono';

  /// 显示名到捆绑字体名的映射
  static const Map<String, String> _bundledFontMap = {
    'HackGen Console': 'HackGenConsole',
    'UDEV Gothic NF': 'UDEVGothicNF',
  };

  /// 根据字体家族名获取 TextStyle
  ///
  /// [fontFamily] 字体家族名
  /// [fontSize] 字号
  /// [height] 行高倍率
  /// [color] 文字颜色
  /// [backgroundColor] 背景色
  /// [fontWeight] 字重
  /// [fontStyle] 字体样式（斜体等）
  /// [decoration] 文本装饰（下划线、删除线等）
  static TextStyle getTextStyle(
    String fontFamily, {
    double? fontSize,
    double? height,
    Color? color,
    Color? backgroundColor,
    FontWeight? fontWeight,
    FontStyle? fontStyle,
    TextDecoration? decoration,
  }) {
    // 使用捆绑多语言字体时
    if (_bundledFontFamilies.contains(fontFamily)) {
      return TextStyle(
        inherit: false, // 禁用样式继承以保持字形度量稳定
        fontFamily: _bundledFontMap[fontFamily],
        fontFamilyFallback: _fontFamilyFallback,
        fontSize: fontSize,
        height: height,
        color: color,
        backgroundColor: backgroundColor,
        fontWeight: fontWeight,
        fontStyle: fontStyle,
        decoration: decoration,
      );
    }

    // 使用 Google Fonts 时
    TextStyle baseStyle;
    switch (fontFamily) {
      case 'JetBrains Mono':
        baseStyle = GoogleFonts.jetBrainsMono(
          fontSize: fontSize,
          height: height,
          color: color,
          backgroundColor: backgroundColor,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          decoration: decoration,
        );
        break;
      case 'Fira Code':
        baseStyle = GoogleFonts.firaCode(
          fontSize: fontSize,
          height: height,
          color: color,
          backgroundColor: backgroundColor,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          decoration: decoration,
        );
        break;
      case 'Source Code Pro':
        baseStyle = GoogleFonts.sourceCodePro(
          fontSize: fontSize,
          height: height,
          color: color,
          backgroundColor: backgroundColor,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          decoration: decoration,
        );
        break;
      case 'Roboto Mono':
        baseStyle = GoogleFonts.robotoMono(
          fontSize: fontSize,
          height: height,
          color: color,
          backgroundColor: backgroundColor,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          decoration: decoration,
        );
        break;
      case 'Ubuntu Mono':
        baseStyle = GoogleFonts.ubuntuMono(
          fontSize: fontSize,
          height: height,
          color: color,
          backgroundColor: backgroundColor,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          decoration: decoration,
        );
        break;
      case 'Inconsolata':
        baseStyle = GoogleFonts.inconsolata(
          fontSize: fontSize,
          height: height,
          color: color,
          backgroundColor: backgroundColor,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          decoration: decoration,
        );
        break;
      default:
        // 默认使用 JetBrains Mono
        baseStyle = GoogleFonts.jetBrainsMono(
          fontSize: fontSize,
          height: height,
          color: color,
          backgroundColor: backgroundColor,
          fontWeight: fontWeight,
          fontStyle: fontStyle,
          decoration: decoration,
        );
    }

    // 追加字体回退并禁用继承
    return baseStyle.copyWith(
      fontFamilyFallback: _fontFamilyFallback,
      inherit: false,
    );
  }
}
