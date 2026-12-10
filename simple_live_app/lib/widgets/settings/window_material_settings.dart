import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/services/window_appearance_controller.dart';
import 'package:simple_live_app/widgets/settings/settings_card.dart';

class WindowMaterialSettings extends GetView<WindowAppearanceController> {
  const WindowMaterialSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
        child: Obx(() => Column(children: [
              ListTile(
                leading: const Icon(Icons.layers_outlined),
                title: Text(controller.isAndroid ? '界面材质' : '窗口材质'),
                subtitle: Text(
                    controller.selected.value == controller.effective.value
                        ? '立即生效，自动记住选择'
                        : '当前系统使用${controller.effective.value.label}，保留原选择'),
              ),
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _buildPicker(context, controller.selected.value),
                  )),
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                          controller.isAndroid
                              ? '手机端使用应用内仿材质背景，随深浅色主题变化；不读取壁纸、不透出其他应用。'
                              : '云母适用于 Windows 11。不支持的效果自动回退；高对比度或关闭系统透明效果时使用纯色。',
                          style: Theme.of(context).textTheme.bodySmall))),
            ])));
  }

  Widget _buildPicker(BuildContext context, WindowMaterial selected) {
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(12);
    final label = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(selected.label)),
        const SizedBox(width: 12),
        const Icon(Icons.expand_more_rounded, size: 20),
      ],
    );
    Widget trigger(VoidCallback onPressed) => OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: colors.onSurface,
            side: BorderSide(color: colors.outlineVariant),
            shape: RoundedRectangleBorder(borderRadius: radius),
            minimumSize: Size(0, controller.isAndroid ? 48 : 40),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          ),
          onPressed: onPressed,
          child: label,
        );

    if (controller.isAndroid) {
      return trigger(() => _showMaterialDialog(context, selected));
    }

    return MenuAnchor(
      animated: !MediaQuery.disableAnimationsOf(context),
      alignmentOffset: const Offset(0, 6),
      crossAxisUnconstrained: false,
      clipBehavior: Clip.antiAlias,
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomStart,
        fixedSize: const WidgetStatePropertyAll(Size(232, double.infinity)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: colors.outlineVariant),
        )),
        backgroundColor: WidgetStatePropertyAll(colors.surfaceContainerHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(4),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
      ),
      menuChildren: [
        for (final material in WindowMaterial.values)
          MenuItemButton(
            autofocus: material == selected,
            style: MenuItemButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => controller.setMaterial(material),
            child: _MaterialChoice(material: material, selected: selected),
          ),
      ],
      builder: (context, menu, child) => Semantics(
        expanded: menu.isOpen,
        child: trigger(() => menu.isOpen ? menu.close() : menu.open()),
      ),
    );
  }

  Future<void> _showMaterialDialog(
      BuildContext context, WindowMaterial selected) async {
    final appearance = controller;
    final material = await showDialog<WindowMaterial>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
            ),
      builder: (context) {
        final theme = Theme.of(context);
        return Dialog(
          constraints: const BoxConstraints.tightFor(width: 300),
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          clipBehavior: Clip.antiAlias,
          elevation: 6,
          backgroundColor: theme.colorScheme.surfaceContainerHigh,
          surfaceTintColor: Colors.transparent,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Semantics(
                    header: true,
                    child: Text('选择界面材质', style: theme.textTheme.titleMedium),
                  ),
                ),
                for (final material in WindowMaterial.values)
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => Navigator.of(context).pop(material),
                    child: _MaterialChoice(
                      material: material,
                      selected: selected,
                      minHeight: 48,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (material != null) await appearance.setMaterial(material);
  }
}

class _MaterialChoice extends StatelessWidget {
  const _MaterialChoice({
    required this.material,
    required this.selected,
    this.minHeight = 44,
  });

  final WindowMaterial material;
  final WindowMaterial selected;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isSelected = material == selected;
    return Semantics(
      selected: isSelected,
      child: Ink(
        decoration: BoxDecoration(
          color: isSelected ? colors.primary.withValues(alpha: 0.12) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight - 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  material.label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurface,
                    fontWeight: isSelected ? FontWeight.w600 : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 20,
                child: isSelected
                    ? Icon(Icons.check_rounded, color: colors.primary, size: 20)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
