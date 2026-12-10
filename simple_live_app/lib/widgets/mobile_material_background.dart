import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/services/window_appearance_controller.dart';

/// 静态应用内仿材质，无逐帧模糊、壁纸读取或视频采样。
/// 内容保持同一父子路径，切换材质不销毁播放器状态。
class MobileMaterialBackground extends StatelessWidget {
  final WindowAppearanceController controller;
  final Widget child;
  const MobileMaterialBackground(
      {super.key, required this.controller, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Obx(() {
      final material = controller.effective.value;
      final solid = material == WindowMaterial.solid;
      final dark = theme.brightness == Brightness.dark;
      final surface = dark
          ? Color.alphaBlend(
              theme.scaffoldBackgroundColor, theme.colorScheme.surface)
          : AppColors.lightCanvas;
      // 不对整个内容设置 Opacity，文字与直播画面始终保持不透明。
      return DecoratedBox(
        decoration: BoxDecoration(
          color: solid ? surface : null,
          gradient: _gradient(material, dark),
        ),
        child: child,
      );
    });
  }

  Gradient? _gradient(WindowMaterial material, bool dark) {
    // Draw one opaque gradient. Broad, soft color fields suggest frosted glass
    // without sampling the wallpaper, other windows or the live video.
    final colors = switch (material) {
      WindowMaterial.lightAcrylic => dark
          ? const [Color(0xFF334455), Color(0xFF263442), Color(0xFF222A34)]
          : const [Color(0xFFF8FAFD), Color(0xFFEBF1F8), Color(0xFFDBE6F3)],
      WindowMaterial.acrylic => dark
          ? const [Color(0xFF2C3D4F), Color(0xFF314458), Color(0xFF223042)]
          : const [Color(0xFFD6E2EE), Color(0xFFE4EDF7), Color(0xFFD4E2F4)],
      WindowMaterial.mica => dark
          ? const [Color(0xFF30363D), Color(0xFF292E35), Color(0xFF232932)]
          : const [Color(0xFFF0F1F3), Color(0xFFDEE4EB), Color(0xFFD8E1EB)],
      WindowMaterial.micaAlt => dark
          ? const [Color(0xFF34415A), Color(0xFF2F4060), Color(0xFF233148)]
          : const [Color(0xFFE2EBF8), Color(0xFFD6E4F7), Color(0xFFC6E5FC)],
      WindowMaterial.solid => null,
    };
    if (colors == null) return null;
    final stops = const [0.0, 0.52, 1.0];
    return material == WindowMaterial.lightAcrylic
        ? RadialGradient(
            center: Alignment.topLeft,
            radius: 1.45,
            stops: stops,
            colors: colors)
        : LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: stops,
            colors: colors);
  }
}
