import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/category/category_list_controller.dart';
import 'package:simple_live_app/modules/category/category_list_view.dart';
import 'package:simple_live_app/routes/route_path.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_core/simple_live_core.dart';

class _CategoryController extends CategoryListController {
  _CategoryController(super.site);

  @override
  Future<void> refreshData() async {}
}

class _RefreshController extends CategoryListController {
  _RefreshController(super.site);

  final requests = <Completer<List<AppLiveCategory>>>[];

  @override
  Future<List<AppLiveCategory>> getData(int page, int pageSize) {
    final request = Completer<List<AppLiveCategory>>();
    requests.add(request);
    return request.future;
  }
}

AppLiveCategory _category(String id, String name, int count) => AppLiveCategory(
      id: id,
      name: name,
      children: List.generate(
        count,
        (i) => LiveSubCategory(id: '$i', name: '$name游戏 $i', parentId: id),
      ),
    );

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('分类图标随宽度放大，展开和跳转保持原行为（$brightness）', (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(640, 1280);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(Get.reset);

      final site =
          Site(id: 'test', name: '测试平台', logo: '', liveSite: LiveSite());
      final category = AppLiveCategory(
        id: 'games',
        name: '网游',
        children: List.generate(
          19,
          (i) => LiveSubCategory(id: '$i', name: '测试游戏 $i', parentId: 'games'),
        ),
      );
      final controller = Get.put<CategoryListController>(
        _CategoryController(site),
        tag: site.id,
      );
      controller.list.add(category);
      List<dynamic>? arguments;
      await tester.pumpWidget(GetMaterialApp(
        theme: (brightness == Brightness.light
                ? AppStyle.lightTheme
                : ThemeData(colorScheme: AppColors.darkColorScheme))
            .copyWith(platform: TargetPlatform.windows),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.4)),
          child: child!,
        ),
        home: const Scaffold(body: CategoryListView('test')),
        getPages: [
          GetPage(
            name: RoutePath.kCategoryDetail,
            page: () {
              arguments = Get.arguments as List<dynamic>;
              return const Scaffold(body: Text('分类详情'));
            },
          ),
        ],
      ));
      await tester.pumpAndSettle();

      final expand = find.widgetWithText(TextButton, '显示全部');
      final firstIcon = find.byType(NetImage).first;
      expect(tester.getSize(firstIcon), const Size(52, 52));
      expect(tester.getBottomLeft(expand).dy,
          lessThan(tester.getTopLeft(firstIcon).dy));
      expect(tester.getTopLeft(find.text('测试游戏 2')).dy,
          greaterThan(tester.getTopLeft(find.text('测试游戏 0')).dy));

      tester.view.physicalSize = const Size(2240, 1440);
      await tester.pumpAndSettle();
      expect(tester.getSize(firstIcon), const Size(64, 64));
      expect(tester.getTopLeft(find.text('测试游戏 2')).dy,
          tester.getTopLeft(find.text('测试游戏 0')).dy);
      expect(find.text('测试游戏 18'), findsNothing);

      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(expand, findsNothing);
      expect(find.widgetWithText(TextButton, '收起'), findsOneWidget);
      final lastTile = find.ancestor(
        of: find.text('测试游戏 18'),
        matching: find.byType(InkWell),
      );
      await tester.tap(lastTile);
      await tester.pumpAndSettle();
      expect(arguments, [site, category.children.last]);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Android 窄屏稳定三列，各分区可独立展开收起', (tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(640, 1900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(Get.reset);
    final site = Site(id: 'test', name: '测试', logo: '', liveSite: LiveSite());
    final controller = Get.put<CategoryListController>(
      _CategoryController(site),
      tag: site.id,
    );
    final first = _category('a', '网游', 19);
    final second = _category('b', '手游', 19);
    final small = _category('c', '娱乐', 16);
    controller.list.assignAll([first, second, small]);
    await tester.pumpWidget(GetMaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      builder: (context, child) => MediaQuery(
        data:
            MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.4)),
        child: child!,
      ),
      home: const Scaffold(body: CategoryListView('test')),
    ));
    await tester.pumpAndSettle();
    final row = [
      for (var i = 0; i < 4; i++) tester.getCenter(find.text('网游游戏 $i')),
    ];
    expect(row[0].dy, row[1].dy);
    expect(row[0].dy, row[2].dy);
    expect(row[3].dy, greaterThan(row[0].dy));
    final icon = tester.getSize(find.byType(NetImage).first);
    expect(icon.width, inInclusiveRange(34.0, 40.0));
    expect(icon.width, icon.height);
    expect(small.canExpand, isFalse);

    final expand = find.widgetWithText(TextButton, '显示全部');
    expect(expand, findsNWidgets(2));
    final origin = tester.getTopLeft(find.text('网游'));
    final buttonBounds = tester.getRect(expand.first);
    await tester.tap(expand.first);
    await tester.pumpAndSettle();
    expect(first.showAll.value, isTrue);
    expect(second.showAll.value, isFalse);
    expect(tester.getTopLeft(find.text('网游')), origin);
    expect(find.text('网游游戏 18'), findsOneWidget);
    final collapse = find.widgetWithText(TextButton, '收起');
    expect(tester.getRect(collapse), buttonBounds);
    await tester.tap(collapse);
    await tester.pumpAndSettle();
    expect(first.showAll.value, isFalse);
    expect(second.showAll.value, isFalse);
    expect(tester.getTopLeft(find.text('网游')), origin);
    expect(find.text('网游游戏 18'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首次加载和下拉刷新无覆盖层，刷新保留列表与展开状态', (tester) async {
    addTearDown(Get.reset);
    final site = Site(id: 'test', name: '测试', logo: '', liveSite: LiveSite());
    final controller = _RefreshController(site);
    Get.put<CategoryListController>(controller, tag: site.id);
    await tester.pumpWidget(const GetMaterialApp(
      home: Scaffold(body: CategoryListView('test')),
    ));
    expect(controller.requests, hasLength(1));
    expect(controller.refreshing.value, isTrue);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    controller.requests.single.complete([_category('a', '网游', 19)]);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '显示全部'));
    await tester.pumpAndSettle();
    expect(controller.requests, hasLength(1));

    final header = find.text('网游');
    final before = tester.getTopLeft(header);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 450));
    await tester.pumpAndSettle();
    expect(controller.requests, hasLength(2));
    expect(controller.refreshing.value, isTrue);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    expect(find.byType(PinnedHeaderSliver), findsNothing);
    expect(tester.getTopLeft(header), before);
    expect(find.text('网游游戏 0'), findsOneWidget);

    controller.scrollToTopOrRefresh();
    expect(controller.requests, hasLength(2));
    controller.requests.last.complete([_category('a', '网游', 20)]);
    await tester.pumpAndSettle();
    expect(controller.refreshing.value, isFalse);
    expect(find.widgetWithText(TextButton, '收起'), findsOneWidget);
    expect(controller.list.single.children, hasLength(20));
    expect(tester.getTopLeft(header), before);
    expect(tester.takeException(), isNull);
  });
}
