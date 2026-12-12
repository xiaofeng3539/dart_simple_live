import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/modules/category/category_list_controller.dart';
import 'package:simple_live_app/routes/app_navigation.dart';
import 'package:simple_live_app/widgets/keep_alive_wrapper.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_core/simple_live_core.dart';

class CategoryListView extends StatefulWidget {
  const CategoryListView(this.tag, {super.key});

  final String tag;

  @override
  State<CategoryListView> createState() => _CategoryListViewState();
}

class _CategoryListViewState extends State<CategoryListView> {
  late final _controller = Get.find<CategoryListController>(tag: widget.tag);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controller.list.isEmpty) {
        unawaited(_controller.refreshData());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final android = Theme.of(context).platform == TargetPlatform.android;
    final sectionPadding = android ? 8.0 : 12.0;
    final gap = android ? 4.0 : 8.0;
    final fontSize = android ? 12.0 : 13.0;
    return KeepAliveWrapper(
      child: LayoutBuilder(builder: (context, constraints) {
        final width = constraints.maxWidth;
        final inset = math.max(android ? 8.0 : 12.0, (width - 1560) / 2);
        final contentWidth = width - inset * 2 - sectionPadding * 2;
        final columns = android
            ? 3
            : (contentWidth < 246
                ? 1
                : ((contentWidth + gap) ~/ 154).clamp(2, 8));
        final iconSize = android
            ? ((contentWidth - gap * 2) / 3 * .38).clamp(0.0, 56.0)
            : (width < 460 ? 52.0 : (width < 800 ? 56.0 : 64.0));
        final labelSize = MediaQuery.textScalerOf(context).scale(fontSize);
        final grid = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: gap,
          mainAxisSpacing: 4,
          mainAxisExtent: math.max(
            48.0,
            math.max(iconSize + 14, labelSize * 2.5 + 14),
          ),
        );
        return RefreshIndicator.noSpinner(
          onRefresh: _controller.refreshData,
          child: Obx(
            () => CustomScrollView(
              controller: _controller.scrollController,
              physics: const AlwaysScrollableScrollPhysics(
                parent: ClampingScrollPhysics(),
              ),
              slivers: [
                const SliverToBoxAdapter(child: SizedBox(height: 12)),
                for (final category in _controller.list)
                  SliverPadding(
                    key: ValueKey(category.id),
                    padding: EdgeInsets.fromLTRB(inset, 0, inset, 14),
                    sliver: _CategorySection(
                      category: category,
                      grid: grid,
                      iconSize: iconSize,
                      sectionPadding: sectionPadding,
                      compact: android,
                      onSelected: (item) => AppNavigator.toCategoryDetail(
                        site: _controller.site,
                        category: item,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      }),
    );
  }
}

class _CategorySection extends StatelessWidget {
  const _CategorySection({
    required this.category,
    required this.grid,
    required this.iconSize,
    required this.sectionPadding,
    required this.compact,
    required this.onSelected,
  });

  final AppLiveCategory category;
  final SliverGridDelegate grid;
  final double iconSize;
  final double sectionPadding;
  final bool compact;
  final ValueChanged<LiveSubCategory> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final surface = colors.surfaceContainerLow;
    final titleStyle = theme.textTheme.titleMedium?.copyWith(
      color: colors.onSurface,
      fontWeight: FontWeight.w700,
    );
    final buttonLabelWidth = MediaQuery.textScalerOf(context).scale(14) * 4 + 4;
    return Obx(() {
      final expanded = category.showAll.value;
      final items =
          expanded || !category.canExpand ? category.children : category.take15;
      return DecoratedSliver(
        decoration: BoxDecoration(
          color: surface.withValues(alpha: .74),
          borderRadius: BorderRadius.circular(16),
        ),
        sliver: SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: Material(
                color: surface,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(16)),
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 18, end: 10),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              category.name,
                              style: titleStyle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        if (category.canExpand)
                          TextButton.icon(
                            onPressed: () => category.showAll.value = !expanded,
                            iconAlignment: IconAlignment.end,
                            label: SizedBox(
                              width: buttonLabelWidth,
                              child: Text(
                                expanded ? '收起' : '显示全部',
                                textAlign: TextAlign.end,
                              ),
                            ),
                            icon: Icon(
                              expanded
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                              size: 18,
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding:
                  EdgeInsets.fromLTRB(sectionPadding, 2, sectionPadding, 12),
              sliver: SliverGrid.builder(
                gridDelegate: grid,
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return _CategoryItem(
                    item: item,
                    iconSize: iconSize,
                    compact: compact,
                    onTap: () => onSelected(item),
                  );
                },
              ),
            ),
          ],
        ),
      );
    });
  }
}

class _CategoryItem extends StatelessWidget {
  const _CategoryItem({
    required this.item,
    required this.iconSize,
    required this.compact,
    required this.onTap,
  });

  final LiveSubCategory item;
  final double iconSize;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const radius = BorderRadius.all(Radius.circular(12));
    return Tooltip(
      message: item.name,
      excludeFromSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          overlayColor: WidgetStateProperty.resolveWith((states) {
            final active = states.contains(WidgetState.focused) ||
                states.contains(WidgetState.pressed);
            return colors.primary.withValues(alpha: active ? .23 : .12);
          }),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 4 : 6),
            child: Row(
              children: [
                NetImage(
                  item.pic ?? '',
                  width: iconSize,
                  height: iconSize,
                  borderRadius: 10,
                ),
                SizedBox(width: compact ? 5 : 9),
                Expanded(
                  child: Text(
                    item.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onSurface,
                      fontSize: compact ? 12 : 13,
                      height: 1.2,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
