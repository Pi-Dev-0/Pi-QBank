import 'package:flutter/material.dart';
import 'package:pi_qbank/pages/newspaper_page.dart';
import 'package:pi_qbank/widgets/custom_app_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'package:pi_qbank/constants/app_colors.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;

import 'package:pi_qbank/widgets/loading_widget.dart';
import 'package:pi_qbank/widgets/delete_confirmation_dialog.dart';

class NewspaperListPage extends StatefulWidget {
  const NewspaperListPage({super.key});

  @override
  State<NewspaperListPage> createState() => _NewspaperListPageState();
}

class _NewspaperListPageState extends State<NewspaperListPage> {
  static const String kAppScriptUrl =
      'https://script.google.com/macros/s/AKfycbzMbcCYnPBv4hhpdAkAmPRbMoXraZevTZxSB-AuC7FxN_2KGJgJauycgFEWEwgPRIf7hQ/exec';
  static const MethodChannel _widgetChannel =
      MethodChannel('com.pi.mathematics/newspaper_widget');

  String _getFaviconUrl(String url) {
    final uri = Uri.parse(url);
    return 'https://www.google.com/s2/favicons?sz=64&domain=${uri.host}';
  }

  List<Map<String, dynamic>> newsChannels = [];
  List<Map<String, dynamic>> _customNewsChannels = [];
  Set<String> _favoriteNewspapers = {};
  Set<String> _hiddenNewspapers = {};
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadFavorites()
        .then((_) => _loadCustomNews())
        .then((_) => _fetchNewsChannels());
  }

  Future<void> _fetchNewsChannels() async {
    try {
      final response = await http.get(Uri.parse(kAppScriptUrl));

      if (response.statusCode == 200) {
        final List<dynamic> data = json.decode(response.body);

        if (!mounted) return;
        setState(() {
          newsChannels =
              data.where((item) => item['Type'] == 'News').map((item) {
            return {
              'name': item['Name'],
              'url': item['Link'],
              'favicon': _getFaviconUrl(item['Link'])
            };
          }).toList();
          _isLoading = false;
        });
        await _saveWidgetNewspapers();
      } else {
        throw Exception('Failed to load news channels');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // Keep local/custom sources usable while offline.
        if (newsChannels.isEmpty && _customNewsChannels.isEmpty) {
          _errorMessage = e.toString();
        }
        _isLoading = false;
      });
    }
  }

  late SharedPreferences _prefs;

  Future<void> _loadFavorites() async {
    _prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _favoriteNewspapers =
          _prefs.getStringList('favoriteNewspapers')?.toSet() ?? {};
      _hiddenNewspapers =
          _prefs.getStringList('hiddenNewspapers')?.toSet() ?? {};
    });
  }

  Future<void> _saveFavorites() async {
    await _prefs.setStringList(
        'favoriteNewspapers', _favoriteNewspapers.toList());
  }

  Future<void> _saveHiddenNewspapers() async {
    await _prefs.setStringList('hiddenNewspapers', _hiddenNewspapers.toList());
  }

  Future<void> _loadCustomNews() async {
    final raw = _prefs.getString('customNewspapers');
    final loaded = <Map<String, dynamic>>[];
    if (raw != null) {
      try {
        final decoded = json.decode(raw);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is Map && entry['url'] is String) {
              loaded.add({
                'name': (entry['name'] as String?) ?? 'Custom News',
                'url': entry['url'] as String,
                'favicon': _getFaviconUrl(entry['url'] as String),
              });
            }
          }
        }
      } catch (_) {
        // Ignore malformed custom news entries.
      }
    }
    if (!mounted) return;
    setState(() => _customNewsChannels = loaded);
  }

  Future<void> _saveCustomNews() async {
    await _prefs.setString(
        'customNewspapers', json.encode(_customNewsChannels));
  }

  void _addCustomNews(String name, String url) {
    final isDuplicate = _customNewsChannels.any((c) => c['url'] == url);
    if (isDuplicate) return;
    setState(() {
      _customNewsChannels = [
        ..._customNewsChannels,
        {'name': name, 'url': url, 'favicon': _getFaviconUrl(url)},
      ];
    });
    _saveCustomNews();
    _saveWidgetNewspapers();
  }

  bool _isCustomUrl(String url) =>
      _customNewsChannels.any((channel) => channel['url'] == url);

  Future<void> _removeChannel(Map<String, dynamic> channel) async {
    final url = channel['url'] as String;
    final name = channel['name']?.toString() ?? 'Source';
    final snapshot = _RemovedChannelSnapshot(
      List<Map<String, dynamic>>.from(_customNewsChannels),
      Set<String>.from(_favoriteNewspapers),
      Set<String>.from(_hiddenNewspapers),
    );

    setState(() {
      _favoriteNewspapers.remove(url);
      _hiddenNewspapers.add(url);
      if (_isCustomUrl(url)) {
        _customNewsChannels =
            _customNewsChannels.where((item) => item['url'] != url).toList();
      }
    });
    await _saveFavorites();
    await _saveHiddenNewspapers();
    await _saveCustomNews();
    // Refreshing widget icons can be slow; don't hold up user feedback.
    _saveWidgetNewspapers();

    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$name removed from your list'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => _restoreRemovedChannel(snapshot),
          ),
        ),
      );
  }

  Future<void> _restoreRemovedChannel(_RemovedChannelSnapshot snapshot) async {
    setState(() {
      _customNewsChannels = snapshot.custom;
      _favoriteNewspapers = snapshot.favorites;
      _hiddenNewspapers = snapshot.hidden;
    });
    await _saveCustomNews();
    await _saveFavorites();
    await _saveHiddenNewspapers();
    await _saveWidgetNewspapers();
  }

  Future<void> _restoreAllHidden() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restore hidden sources?'),
        content: const Text('All sources you swiped away will appear again.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Restore all'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _hiddenNewspapers.clear());
    await _saveHiddenNewspapers();
    await _saveWidgetNewspapers();
  }

  Future<void> _showAddCustomNewsDialog() async {
    final nameController = TextEditingController();
    final urlController = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.white,
        title: const Text('Add Custom News'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Name',
                hintText: 'e.g. My Daily News',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: urlController,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'RSS or website URL',
                hintText: 'https://example.com/rss.xml',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = nameController.text.trim();
              final urlText = urlController.text.trim();
              final uri = Uri.tryParse(urlText);
              final isValid = name.isNotEmpty &&
                  uri != null &&
                  (uri.scheme == 'http' || uri.scheme == 'https') &&
                  uri.host.isNotEmpty;
              if (!isValid) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(
                      content: Text(
                          'Please enter a valid name and an http(s) URL.')),
                );
                return;
              }
              Navigator.pop(dialogContext, true);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );

    if (confirmed ?? false) {
      _addCustomNews(nameController.text.trim(), urlController.text.trim());
    }
  }

  Future<void> _saveWidgetNewspapers() async {
    final prefs = await SharedPreferences.getInstance();
    final oldChannels = <String, Map<String, dynamic>>{};
    final oldRaw = prefs.getString('newspaper_widget_channels_v1');
    if (oldRaw != null) {
      try {
        for (final channel in json.decode(oldRaw) as List<dynamic>) {
          if (channel is Map<String, dynamic> && channel['url'] is String) {
            oldChannels[channel['url'] as String] = channel;
          }
        }
      } catch (_) {
        // Refresh malformed or outdated cached widget data from the channel list.
      }
    }

    final allChannels = <Map<String, dynamic>>[
      ...newsChannels,
      ..._customNewsChannels.map((c) => Map<String, dynamic>.from(c)),
    ]
        .where(
            (channel) => !_hiddenNewspapers.contains(channel['url'] as String))
        .toList();

    final widgetChannels = await Future.wait(allChannels.map((channel) async {
      final url = channel['url'] as String;
      final existingIcon = oldChannels[url]?['iconBase64'] as String?;
      var iconBase64 = existingIcon;
      if (iconBase64 == null) {
        try {
          final response = await http
              .get(Uri.parse(channel['favicon'] as String))
              .timeout(const Duration(seconds: 5));
          if (response.statusCode == 200) {
            iconBase64 = base64Encode(response.bodyBytes);
          }
        } catch (_) {
          // The widget can use its fallback icon when a site favicon is unavailable.
        }
      }
      return {
        'name': channel['name'],
        'url': url,
        'favorite': _favoriteNewspapers.contains(url),
        if (iconBase64 != null) 'iconBase64': iconBase64,
      };
    }));

    await prefs.setString(
      'newspaper_widget_channels_v1',
      json.encode(widgetChannels),
    );
    try {
      await _widgetChannel.invokeMethod<void>('refresh');
    } on MissingPluginException {
      // The Android widget bridge is available only on Android.
    } on PlatformException {
      // A widget refresh failure should not interrupt newspaper browsing.
    }
  }

  @override
  Widget build(BuildContext context) {
    // Separate favorite and non-favorite channels, combining server and
    // user-added custom newspapers with favorites on top.
    final List<Map<String, dynamic>> allChannels = [
      ...newsChannels,
      ..._customNewsChannels.map((c) => Map<String, dynamic>.from(c)),
    ];

    final List<Map<String, dynamic>> favoriteChannels = [];
    final List<Map<String, dynamic>> nonFavoriteChannels = [];

    for (var channel in allChannels) {
      if (_hiddenNewspapers.contains(channel['url']!)) continue;
      if (_favoriteNewspapers.contains(channel['url']!)) {
        favoriteChannels.add(channel);
      } else {
        nonFavoriteChannels.add(channel);
      }
    }

    // Combine them with favorites at the top
    final List<Map<String, dynamic>> displayedChannels = [
      ...favoriteChannels,
      ...nonFavoriteChannels,
    ];

    return Scaffold(
      backgroundColor: AppColors.lightBlueGrey, // Softer background color
      appBar: CustomAppBar(
        title: 'Select News Provider',
        actions: [
          if (_hiddenNewspapers.isNotEmpty)
            IconButton(
              tooltip: 'Restore hidden sources',
              icon: const Icon(Icons.restore_rounded),
              onPressed: _restoreAllHidden,
            ),
          IconButton(
            tooltip: 'Add custom news',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _showAddCustomNewsDialog(),
          ),
        ],
      ),
      body: _isLoading
          ? const LoadingWidget(loadingText: 'Loading Newspapers...')
          : _errorMessage != null
              ? Center(child: Text('Error: $_errorMessage'))
              : ListView.builder(
                  padding: const EdgeInsets.all(8.0),
                  itemCount: displayedChannels.length,
                  itemBuilder: (context, index) {
                    final channel = displayedChannels[index];
                    final isFavorite =
                        _favoriteNewspapers.contains(channel['url']!);
                    return Dismissible(
                      key: ValueKey(
                        '${_isCustomUrl(channel['url'] as String) ? 'custom' : 'server'}_${channel['url']}',
                      ),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        color: AppColors.redError,
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.delete_outline, color: Colors.white),
                            SizedBox(width: 8),
                            Text(
                              'Remove',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      confirmDismiss: (_) => showDeleteConfirmationDialog(
                        context: context,
                        title: 'Remove news source?',
                        message:
                            'This source will be removed from your local list.',
                        paperTitle: channel['name']?.toString(),
                        paperSubtitle: channel['url']?.toString(),
                        confirmLabel: 'Remove',
                        confirmIcon: Icons.delete_outline,
                        confirmColor: AppColors.redError,
                      ),
                      onDismissed: (_) => _removeChannel(channel),
                      child: Card(
                        color: AppColors
                            .white, // Explicitly set card background to white
                        margin: const EdgeInsets.symmetric(
                            vertical: 8, horizontal: 12),
                        elevation: 4,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => NewspaperPage(
                                  name: channel['name']!,
                                  url: channel['url']!,
                                ),
                              ),
                            );
                          },
                          splashColor: AppColors.deepPurple.withOpacity(0.1),
                          highlightColor:
                              AppColors.deepPurple.withOpacity(0.05),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                vertical: 14, horizontal: 16),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8.0),
                                  child: Image.network(
                                    channel['favicon']!,
                                    width: 32,
                                    height: 32,
                                    fit: BoxFit.cover,
                                    errorBuilder: (context, error, stackTrace) {
                                      return Icon(Icons.newspaper,
                                          color: AppColors.redError);
                                    },
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Text(
                                    channel['name']!,
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.darkGrey,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  icon: Icon(
                                    isFavorite
                                        ? Icons.favorite
                                        : Icons.favorite_border,
                                    color: isFavorite
                                        ? AppColors.redError
                                        : AppColors.lightGrey,
                                  ),
                                  onPressed: () async {
                                    setState(() {
                                      if (isFavorite) {
                                        _favoriteNewspapers
                                            .remove(channel['url']!);
                                      } else {
                                        _favoriteNewspapers
                                            .add(channel['url']!);
                                      }
                                    });
                                    await _saveFavorites();
                                    await _saveWidgetNewspapers();
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

class _RemovedChannelSnapshot {
  const _RemovedChannelSnapshot(this.custom, this.favorites, this.hidden);

  final List<Map<String, dynamic>> custom;
  final Set<String> favorites;
  final Set<String> hidden;
}
