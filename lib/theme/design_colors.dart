import 'package:flutter/material.dart';

/// HTMLデザイン仕様に基づくカラーパレット
class DesignColors {
  DesignColors._();

  // Primary Colors
  static const primary = Color(0xFF00C0D1);
  static const primaryDark = Color(0xFF009AA8);
  static const secondary = Color(0xFFF59E0B); // オレンジ/アンバー

  // Background Colors
  static const backgroundDark = Color(0xFF0E0E11);
  static const backgroundLight = Color(0xFFF9FAFB);

  // Surface Colors
  static const surfaceDark = Color(0xFF1E1F27);
  static const canvasDark = Color(0xFF101116);
  static const inputDark = Color(0xFF0B0F13);

  // Border Colors
  static const borderDark = Color(0xFF2A2B36);
  static const borderLight = Color(0xFFE5E7EB);

  // Text Colors (Dark Theme)
  static const textPrimary = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFF9CA3AF);
  static const textMuted = Color(0xFF6B7280);

  // Text Colors (Light Theme)
  static const textPrimaryLight = Color(0xFF111827);
  static const textSecondaryLight = Color(0xFF4B5563);
  // 浅色次要文字：白/浅灰/键帽灰底上对比度均 ≥ 4.85:1（WCAG AA 4.5:1）。
  static const textMutedLight = Color(0xFF5A6472);

  // 浅色专用高对比前景色（背景填充仍用 primary/secondary/success/error 原色）
  // primaryLight: 浅底文字 5.1~6.3:1、白字在其上 6.32:1。
  static const primaryLight = Color(0xFF006A76);
  // secondaryTextLight: 浅琥珀底上 5.66:1、白底上 7.13:1。
  static const secondaryTextLight = Color(0xFF7A4F00);
  // successTextLight: 浅绿底上 5.51:1。
  static const successTextLight = Color(0xFF166534);
  // errorTextLight: 白底/浅灰底上 5.88~6.47:1。
  static const errorTextLight = Color(0xFFB91C1C);

  // 浅色强调键不透明浅底色（原 alpha 0.3 半透明会透出下层黑色 boxShadow 致底色发灰变浑）
  // 搭配上方深色文字色对比度分别为 5.13:1 / 5.90:1 / 5.82:1。
  static const keyRetBackgroundLight = Color(0xFFC2F0F4);
  static const keySretBackgroundLight = Color(0xFFFDE7C0);
  static const keyActiveBackgroundLight = Color(0xFFCBF1DA);

  // Surface Colors (Light Theme)
  static const surfaceLight = Color(0xFFFFFFFF);
  static const canvasLight = Color(0xFFF3F4F6);
  static const inputLight = Color(0xFFF9FAFB);

  // Status Colors
  static const success = Color(0xFF22C55E);
  static const error = Color(0xFFEF4444);
  static const warning = Color(0xFFF59E0B);

  // Terminal Colors
  static const terminalGreen = Color(0xFF22C55E);
  static const terminalBlue = Color(0xFF3B82F6);
  static const terminalRed = Color(0xFFEF4444);
  static const terminalYellow = Color(0xFFEAB308);
  static const terminalCyan = Color(0xFF06B6D4);
  static const terminalMagenta = Color(0xFFA855F7);

  // Special Keys Bar Colors (Dark)
  static const keyBackground = Color(0xFF2A2B35);
  static const keyBackgroundHover = Color(0xFF353640);
  static const footerBackground = Color(0xFF14151A);

  // Special Keys Bar Colors (Light)
  static const keyBackgroundLight = Color(0xFFE5E7EB);
  static const keyBackgroundHoverLight = Color(0xFFD1D5DB);
  static const footerBackgroundLight = Color(0xFFF3F4F6);

  // Status Card Colors (Dark)
  static const connectedCardDark = Color(0xFF14532D);
  static const connectedCardBorderDark = Color(0xFF166534);
  static const connectedCardTextDark = Color(0xFF4ADE80);
  static const connectingCardDark = Color(0xFF153E42);
  static const connectingCardBorderDark = Color(0xFF1F5F66);

  // Status Card Colors (Light)
  static const connectedCardLight = Color(0xFFDCFCE7);
  static const connectedCardBorderLight = Color(0xFF86EFAC);
  static const connectedCardTextLight = Color(0xFF166534);
  static const connectingCardLight = Color(0xFFE0F7FA);
  static const connectingCardBorderLight = Color(0xFF80DEEA);
}
