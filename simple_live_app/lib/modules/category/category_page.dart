import 'package:simple_live_app/widgets/app_top_bar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/category/category_controller.dart';
import 'package:simple_live_app/modules/category/category_list_controller.dart';
import 'package:simple_live_app/modules/category/category_list_view.dart';

class CategoryPage extends GetView<CategoryController> {
  const CategoryPage({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final platforms = TabBarView(
      controller: controller.tabController,
      children:
          Sites.supportSites.map((site) => CategoryListView(site.id)).toList(),
    );
    final scrollBehavior = ScrollConfiguration.of(context);
    return Scaffold(
      appBar: appTopBar(
        context,
        titleSpacing: 8,
        title: TabBar(
          controller: controller.tabController,
          padding: EdgeInsets.zero,
          tabAlignment: TabAlignment.center,
          tabs: Sites.supportSites.map(
            (e) {
              final list = Get.find<CategoryListController>(tag: e.id);
              return Tab(
                child: Row(
                  children: [
                    SizedBox.square(
                      dimension: 24,
                      child: Obx(
                        () => list.refreshing.value
                            ? Tooltip(
                                message: '正在刷新分类',
                                child: Semantics(
                                  liveRegion: true,
                                  label: '${e.name}正在刷新分类',
                                  child: const Icon(Icons.sync, size: 18),
                                ),
                              )
                            : Image.asset(e.logo),
                      ),
                    ),
                    AppStyle.hGap8,
                    Text(e.name),
                  ],
                ),
              );
            },
          ).toList(),
          labelPadding: AppStyle.edgeInsetsH20,
          isScrollable: true,
          indicatorSize: TabBarIndicatorSize.label,
        ),
      ),
      body: Theme.of(context).platform == TargetPlatform.windows
          ? ScrollConfiguration(
              behavior: scrollBehavior.copyWith(dragDevices: {
                ...scrollBehavior.dragDevices,
                PointerDeviceKind.mouse,
              }),
              child: platforms,
            )
          : platforms,
    );
  }
}
