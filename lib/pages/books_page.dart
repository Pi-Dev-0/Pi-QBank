import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../widgets/book_library_view.dart';

/// Browse the encrypted Books registry.
///
/// Fetching, filtering and PDF actions live in [BookLibraryView] so Books and
/// Guide Books share one consistent, tested experience.
class BooksPage extends StatelessWidget {
  const BooksPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const BookLibraryView(
      title: 'Books',
      apiUrl: AppConfig.booksApi,
      category: 'Books',
      encrypted: true,
      encryptionKey: 'BOOKS_SECRET_KEY',
      storageKey: 'books_selected_class',
      showDrawer: false,
    );
  }
}
