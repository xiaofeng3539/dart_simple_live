import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/follow_user/follow_category_group.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
import 'package:simple_live_app/widgets/rotating_refresh_button.dart';

class WindowsFollowSidebar extends StatefulWidget {
  const WindowsFollowSidebar({super.key, required this.room});

  final LiveRoomController room;

  @override
  State<WindowsFollowSidebar> createState() => _WindowsFollowSidebarState();
}

class _WindowsFollowSidebarState extends State<WindowsFollowSidebar> {
  static const _cardStyle = FollowUserItemCompactStyle(
    avatarSize: 30,
    titleFontSize: 12.5,
    metaFontSize: 10.5,
    siteLogoSize: 13,
    padding: EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    borderRadius: 8,
    avatarSpacing: 7,
  );

  final _categoryOrder = <String>[];
  final _collapsed = <String>{};
  final _searchCollapsed = <String>{};
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final service = FollowService.instance;
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 7, 8, 5),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  style: theme.textTheme.bodySmall,
                  decoration: const InputDecoration(
                    hintText: '搜索主播、游戏或平台',
                    prefixIcon: Icon(Icons.search, size: 17),
                    prefixIconConstraints: BoxConstraints(minWidth: 32),
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 8),
                  ),
                  onChanged: (value) => setState(() {
                    _query = value.trim().toLowerCase();
                    _searchCollapsed.clear();
                  }),
                ),
              ),
              const SizedBox(width: 4),
              Obx(() => RotatingRefreshButton(
                    refreshing: service.updating.value,
                    tooltip: '刷新关注状态',
                    iconSize: 18,
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints.tightFor(width: 36, height: 36),
                    onPressed: () => service.refreshManual(),
                  )),
            ],
          ),
        ),
        Expanded(child: Obx(() => _buildGroups(context, service))),
      ],
    );
  }

  Widget _buildGroups(BuildContext context, FollowService service) {
    final users = service.liveList
        .where((user) => Sites.allSites.containsKey(user.siteId));
    final groups = groupFollowUsersByCategory(users);
    final ordered = sortFollowCategoryGroups(
      groups,
      previousOrder: _categoryOrder,
      liveCounts: groups.map((name, members) => MapEntry(name, members.length)),
    );
    final siteOrder = AppSettingsController.instance.siteSort.toList();
    final collapsed = _query.isEmpty ? _collapsed : _searchCollapsed;
    final colors = Theme.of(context).colorScheme;
    final groupSlivers = <Widget>[];
    for (final group in ordered) {
      final members = group.key.toLowerCase().contains(_query)
          ? group.value
          : group.value.where((user) {
              final platform = Sites.allSites[user.siteId]!.name;
              return user.userName.toLowerCase().contains(_query) ||
                  platform.toLowerCase().contains(_query);
            }).toList();
      if (members.isEmpty) continue;
      final expanded = !collapsed.contains(group.key);
      groupSlivers.add(SliverToBoxAdapter(
        key: ValueKey(('follow-heading', group.key)),
        child: Semantics(
          button: true,
          expanded: expanded,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() {
              if (!collapsed.add(group.key)) collapsed.remove(group.key);
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
              child: Row(
                children: [
                  Icon(expanded ? Icons.expand_more : Icons.chevron_right,
                      size: 16, color: colors.onSurfaceVariant),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(group.key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge),
                  ),
                  const SizedBox(width: 8),
                  Text('${group.value.length} 人直播',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          )),
                ],
              ),
            ),
          ),
        ),
      ));
      if (!expanded) continue;
      final sorted = sortFollowCategoryMembers(members, siteOrder);
      final indices = {
        for (var index = 0; index < sorted.length; index++)
          sorted[index].id: index,
      };
      groupSlivers.add(SliverGrid.builder(
        key: ValueKey(('follow-grid', group.key)),
        itemCount: sorted.length,
        findChildIndexCallback: (key) =>
            key is ValueKey<String> ? indices[key.value] : null,
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 398,
          crossAxisSpacing: 6,
          mainAxisSpacing: 4,
          mainAxisExtent: MediaQuery.textScalerOf(context).scale(26) + 20,
        ),
        itemBuilder: (_, index) {
          final user = sorted[index];
          return Obx(
            () => FollowUserItem(
              item: user,
              compactStyle: _cardStyle,
              playingLabelFirst: true,
              playingBackground: colors.primary.withAlpha(38),
              playing: widget.room.rxSite.value.id == user.siteId &&
                  widget.room.rxRoomId.value == user.roomId,
              onTap: () => widget.room
                  .resetRoom(Sites.allSites[user.siteId]!, user.roomId),
            ),
            key: ValueKey(user.id),
          );
        },
      ));
    }
    return CustomScrollView(
      slivers: [
        if (groupSlivers.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(_query.isEmpty ? '暂无直播中的关注主播' : '未找到匹配的主播'),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            sliver: SliverMainAxisGroup(slivers: groupSlivers),
          ),
      ],
    );
  }
}
