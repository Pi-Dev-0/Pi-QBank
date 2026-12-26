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

  static const String kAppScriptUrl =
      'https://script.google.com/macros/s/AKfycbzMbcCYnPBv4hhpdAkAmPRbMoXraZevTZxSB-AuC7FxN_2KGJgJauycgFEWEwgPRIf7hQ/exec';

  @override
  State<NewspaperListPage> createState() => _NewspaperListPageState();
}

class _NewspaperListPageState extends State<NewspaperListPage> {
  static const String kAppScriptUrl = NewspaperListPage.kAppScriptUrl;
  static const MethodChannel _widgetChannel =
      MethodChannel('com.pi.mathematics/newspaper_widget');

  static const String _cachedNewsKey = 'cachedNewsProviders';
  static const Duration _fetchTimeout = Duration(seconds: 15);

  String _getFaviconUrl(String url) {
    final uri = Uri.parse(url);
    return 'https://www.google.com/s2/favicons?sz=64&domain=${uri.host}';
  }

  /// Stable ID for a server source. Never include the list index: inserting
  /// new providers into the Sheet shifts indices and would break saved
  /// hidden-source entries.
  String _serverChannelId(String url) => 'server_${Uri.encodeComponent(url)}';

  List<Map<String, dynamic>> newsChannels = [];
  List<Map<String, dynamic>> _customNewsChannels = [];
  Set<String> _favoriteNewspapers = {};
  List<Map<String, dynamic>> _hiddenNewspapers = [];
  bool _isLoading = true;
  bool _isRefreshing = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadFavorites()
        .then((_) => _loadCustomNews())
        .then((_) => _loadCachedNews())
        .then((_) => _fetchNewsChannels());
  }

  Future<void> _loadCachedNews() async {
    final raw = _prefs.getString(_cachedNewsKey);
    if (raw == null) return;
    try {
      final decoded = json.decode(raw);
      if (decoded is! List) return;
      final cached = decoded
          .whereType<Map>()
          .map((entry) {
            final map = Map<String, dynamic>.from(entry);
            final url = map['url']?.toString() ?? '';
            if (url.isEmpty || (map['name']?.toString() ?? '').isEmpty) {
              return null;
            }
            return <String, dynamic>{
              'id': _serverChannelId(url),
              'name': map['name'].toString(),
              'url': url,
              'favicon': map['favicon']?.toString() ?? _getFaviconUrl(url),
            };
          })
          .whereType<Map<String, dynamic>>()
          .toList();
      if (!mounted) return;
      setState(() => newsChannels = cached);
    } catch (_) {
      // Ignore malformed cache; the fresh fetch will replace it.
    }
  }

  Future<void> _saveCachedNews() async {
    await _prefs.setString(
      _cachedNewsKey,
      json.encode(
        newsChannels
            .map((c) => {
                  'name': c['name'],
                  'url': c['url'],
                  'favicon': c['favicon'],
                })
            .toList(),
      ),
    );
  }

  Future<void> _fetchNewsChannels() async {
    if (!mounted) return;
    setState(() {
      _isRefreshing = true;
      _errorMessage = null;
    });
    try {
      final response =
          await http.get(Uri.parse(kAppScriptUrl)).timeout(_fetchTimeout);

      if (response.statusCode != 200) {
        throw Exception(
            'Failed to load news channels (HTTP ${response.statusCode})');
      }

      final dynamic decoded = json.decode(response.body);
      if (decoded is! List) {
        throw const FormatException('Unexpected news provider response');
      }

      final channels = <Map<String, dynamic>>[];
      final seenUrls = <String>{};
      for (final item in decoded.whereType<Map<String, dynamic>>()) {
        if (item['Type'] != 'News') continue;
        final url = item['Link']?.toString().trim() ?? '';
        final name = item['Name']?.toString().trim() ?? '';
        if (url.isEmpty || name.isEmpty || !seenUrls.add(url)) continue;
        channels.add({
          'id': _serverChannelId(url),
          'name': name,
          'url': url,
          'favicon': _getFaviconUrl(url),
        });
      }

      if (!mounted) return;
      setState(() {
        newsChannels = channels;
        _errorMessage = null;
        _isLoading = false;
        _isRefreshing = false;
      });
      await _saveCachedNews();
      await _saveWidgetNewspapers();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // Keep cached/custom sources usable, but always tell the user the
        // provider list could not be refreshed and offer a retry.
        _errorMessage = 'Could not refresh news providers: $e';
        _isLoading = false;
        _isRefreshing = false;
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
      _hiddenNewspapers = _loadHiddenNewspapers();
    });
  }

  /// Normalises legacy hidden IDs (plain URL or `server_<url>_<index>`) to
  /// the stable ID used for current sources.
  String _normaliseHiddenId(String id, String url) {
    if (url.isEmpty) return id;
    if (id == url || id.startsWith('server_$url')) {
      return _serverChannelId(url);
    }
    // Legacy custom entries (`custom_<url>_<index>`) stay keyed by their ID.
    if (id.startsWith('custom_$url')) return id;
    return id;
  }

  /// Reads hidden sources, migrating the older URL-only and index-based formats.
  List<Map<String, dynamic>> _loadHiddenNewspapers() {
    final raw = _prefs.getString('hiddenNewspapers');
    if (raw == null) return [];
    try {
      final decoded = json.decode(raw);
      if (decoded is! List) return [];
      // Old versions stored a JSON list of plain URL strings.
      if (decoded.isNotEmpty && decoded.first is String) {
        return decoded
            .whereType<String>()
            .where((url) => url.isNotEmpty)
            .map((url) => <String, dynamic>{
                  'id': _serverChannelId(url),
                  'name': url,
                  'url': url,
                  'favicon': _getFaviconUrl(url),
                  'source': 'server',
                  'favorite': _favoriteNewspapers.contains(url),
                })
            .toList();
      }
      return decoded
          .whereType<Map>()
          .map((entry) {
            final map = Map<String, dynamic>.from(entry);
            final url = map['url']?.toString() ?? '';
            final id = map['id']?.toString() ?? url;
            return <String, dynamic>{
              'id': _normaliseHiddenId(id, url),
              'name': map['name']?.toString() ?? 'News source',
              'url': url,
              'favicon': map['favicon']?.toString() ??
                  _getFaviconUrl(url.isEmpty ? 'https://example.com' : url),
              'source': map['source']?.toString() ?? 'server',
              'favorite': map['favorite'] == true,
            };
          })
          .where((entry) => (entry['url'] as String).isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveFavorites() async {
    await _prefs.setStringList(
        'favoriteNewspapers', _favoriteNewspapers.toList());
  }

  Future<void> _saveHiddenNewspapers() async {
    await _prefs.setString('hiddenNewspapers', json.encode(_hiddenNewspapers));
  }

  Future<void> _loadCustomNews() async {
    final raw = _prefs.getString('customNewspapers');
    final loaded = <Map<String, dynamic>>[];
    if (raw != null) {
      try {
        final decoded = json.decode(raw);
        if (decoded is List) {
          for (var index = 0; index < decoded.length; index++) {
            final entry = decoded[index];
            if (entry is Map && entry['url'] is String) {
              final url = entry['url'] as String;
              loaded.add({
                'id': entry['id']?.toString() ?? 'custom_${url}_$index',
                'name': (entry['name'] as String?) ?? 'Custom News',
                'url': url,
                'favicon': _getFaviconUrl(url),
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
    final alreadyAdded = _customNewsChannels.any((c) => c['url'] == url) ||
        newsChannels.any((c) => c['url'] == url);
    if (alreadyAdded) {
      _showMessage('This news source is already in your list');
      return;
    }
    setState(() {
      _errorMessage = null;
      _customNewsChannels = [
        ..._customNewsChannels,
        {
          'id': 'custom_${url}_${DateTime.now().microsecondsSinceEpoch}',
          'name': name,
          'url': url,
          'favicon': _getFaviconUrl(url),
        },
      ];
    });
    _saveCustomNews();
    _saveWidgetNewspapers();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  bool _isCustomUrl(String url) =>
      _customNewsChannels.any((channel) => channel['url'] == url);

  String _channelId(Map<String, dynamic> channel) =>
      channel['id']?.toString() ?? channel['url'] as String;

  bool _isHidden(Map<String, dynamic> channel) {
    final id = _channelId(channel);
    final url = channel['url'] as String;
    final isServer = id.startsWith('server_');
    return _hiddenNewspapers.any((entry) {
      if (entry['id'] == id) return true;
      // Server sources are keyed by URL so Sheet reordering cannot hide or
      // unhide them. Custom entries may share a URL, so keep matching them
      // strictly by their unique ID.
      return isServer && entry['url'] == url;
    });
  }

  Future<void> _removeChannel(Map<String, dynamic> channel) async {
    final id = _channelId(channel);
    final url = channel['url'] as String;
    final name = channel['name']?.toString() ?? 'Source';
    final isCustom = _isCustomUrl(url);
    final hiddenEntry = <String, dynamic>{
      'id': id,
      'name': name,
      'url': url,
      'favicon': channel['favicon']?.toString() ?? _getFaviconUrl(url),
      'source': isCustom ? 'custom' : 'server',
      'favorite': _favoriteNewspapers.contains(url),
    };
    final snapshot = _RemovedChannelSnapshot(
      List<Map<String, dynamic>>.from(_customNewsChannels),
      Set<String>.from(_favoriteNewspapers),
      List<Map<String, dynamic>>.from(_hiddenNewspapers),
    );

    setState(() {
      _favoriteNewspapers.remove(url);
      if (!_hiddenNewspapers.any((entry) =>
          entry['id'] == id ||
          (id.startsWith('server_') && entry['url'] == url))) {
        _hiddenNewspapers = [..._hiddenNewspapers, hiddenEntry];
      }
      if (isCustom) {
        _customNewsChannels = _customNewsChannels
            .where((item) => _channelId(item) != id)
            .toList();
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
    _saveWidgetNewspapers();
  }

  /// Shows every hidden source so the user can restore them one at a time.
  void _showRestoreHiddenSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(
                'Hidden news sources',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Tap restore to bring a source back to your list.',
                style: TextStyle(fontSize: 12, color: AppColors.mediumGrey),
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _hiddenNewspapers.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final entry = _hiddenNewspapers[index];
                  return ListTile(
                    leading: const Icon(Icons.newspaper_outlined,
                        color: AppColors.deepPurple),
                    title: Text(
                      entry['name']?.toString() ?? 'News source',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      entry['url']?.toString() ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: TextButton(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _restoreHiddenEntry(entry);
                      },
                      child: const Text('Restore'),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _restoreHiddenEntry(Map<String, dynamic> entry) async {
    final id = entry['id']?.toString() ?? entry['url']?.toString() ?? '';
    final url = entry['url']?.toString() ?? '';
    if (url.isEmpty) return;

    setState(() {
      _errorMessage = null;
      _hiddenNewspapers =
          _hiddenNewspapers.where((item) => _channelId(item) != id).toList();
      if (entry['source'] == 'custom' &&
          !_customNewsChannels.any((item) => _channelId(item) == id)) {
        _customNewsChannels = [
          ..._customNewsChannels,
          {
            'id': id,
            'name': entry['name'] ?? 'Custom News',
            'url': url,
            'favicon': entry['favicon'] ?? _getFaviconUrl(url),
          },
        ];
      }
      if (entry['favorite'] == true) _favoriteNewspapers.add(url);
    });
    await _saveHiddenNewspapers();
    await _saveCustomNews();
    await _saveFavorites();
    _saveWidgetNewspapers();
    _showMessage('Source restored');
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
    ].where((channel) => !_isHidden(channel)).toList();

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
      if (_isHidden(channel)) continue;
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
        titleWidget: const SizedBox.shrink(),
        actions: [
          if (_hiddenNewspapers.isNotEmpty)
            IconButton(
              tooltip: 'Hidden news sources',
              icon: const Icon(Icons.restore_rounded),
              onPressed: _showRestoreHiddenSheet,
            ),
          IconButton(
            tooltip: 'Add custom news',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _showAddCustomNewsDialog(),
          ),
        ],
      ),
      body: _isLoading && displayedChannels.isEmpty
          ? const LoadingWidget(loadingText: 'Loading Newspapers...')
          : RefreshIndicator(
              onRefresh: _fetchNewsChannels,
              child: ListView.builder(
                padding: const EdgeInsets.all(8.0),
                itemCount:
                    displayedChannels.length + (_errorMessage != null ? 1 : 0),
                itemBuilder: (context, index) {
                  if (_errorMessage != null && index == 0) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Material(
                        color: AppColors.redError.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(12),
                        child: ListTile(
                          leading: const Icon(Icons.error_outline,
                              color: AppColors.redError),
                          title: Text(
                            _errorMessage!,
                            style: const TextStyle(
                                fontSize: 12, color: AppColors.darkGrey),
                          ),
                          trailing: TextButton(
                            onPressed:
                                _isRefreshing ? null : _fetchNewsChannels,
                            child: const Text('Retry'),
                          ),
                        ),
                      ),
                    );
                  }
                  final channel = displayedChannels[
                      index - (_errorMessage != null ? 1 : 0)];
                  final isFavorite =
                      _favoriteNewspapers.contains(channel['url']!);
                  return Dismissible(
                    key: ValueKey(_channelId(channel)),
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
                        highlightColor: AppColors.deepPurple.withOpacity(0.05),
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
                                      _favoriteNewspapers.add(channel['url']!);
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
            ),
    );
  }
}

class _RemovedChannelSnapshot {
  const _RemovedChannelSnapshot(this.custom, this.favorites, this.hidden);

  final List<Map<String, dynamic>> custom;
  final Set<String> favorites;
  final List<Map<String, dynamic>> hidden;
}
