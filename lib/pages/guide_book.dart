import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../widgets/book_library_view.dart';

/// Browse the plain-JSON Guide Books registry.
///
/// Shares all browsing, filtering and PDF behaviour with the Books page.
class GuideBookPage extends StatelessWidget {
  const GuideBookPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const BookLibraryView(
      title: 'Guides',
      apiUrl: AppConfig.guideBookApi,
      category: 'Guide Books',
      storageKey: 'guide_selected_class',
      showDrawer: true,
    );
  }
}
