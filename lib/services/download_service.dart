import 'dart:async';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import 'package:logger/logger.dart';

/// Raised when a download is stopped through [DownloadCancelToken].
class DownloadCancelledException implements Exception {
  const DownloadCancelledException();

  @override
  String toString() => 'Download cancelled';
}

/// Lets the UI stop an in-flight [DownloadService.downloadPDF].
class DownloadCancelToken {
  final List<void Function()> _listeners = [];
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final listener in List<void Function()>.from(_listeners)) {
      listener();
    }
  }

  void _addListener(void Function() listener) => _listeners.add(listener);

  void _removeListener(void Function() listener) => _listeners.remove(listener);
}

class DownloadService {
  static Future<String> getLocalPath() async {
    final directory = await getApplicationDocumentsDirectory();
    return directory.path;
  }

  static Future<bool> isContentDownloaded(String contentId) async {
    final path = await getLocalPath();
    final file = File('$path/$contentId.json');
    return file.exists();
  }

  static Future<String?> downloadPDF({
    required String url,
    required String fileName,
    required Function(double) onProgress,
    DownloadCancelToken? cancelToken,
  }) async {
    final client = http.Client();
    IOSink? sink;
    String? filePath;

    try {
      if (cancelToken?.isCancelled ?? false) {
        throw const DownloadCancelledException();
      }
      final request = http.Request('GET', Uri.parse(url));
      final response = await client.send(request);

      if (response.statusCode != 200) {
        throw Exception('Failed to download file: ${response.statusCode}');
      }

      final contentLength = response.contentLength ?? 0;
      int received = 0;

      final directory = await getTemporaryDirectory();
      filePath = '${directory.path}/$fileName';
      final file = File(filePath);
      final outputSink = file.openWrite();
      sink = outputSink;

      final done = Completer<void>();
      StreamSubscription<List<int>>? subscription;

      void stop() {
        if (done.isCompleted) return;
        subscription?.cancel();
        done.complete();
      }

      subscription = response.stream.listen(
        (chunk) {
          if (cancelToken?.isCancelled ?? false) {
            stop();
            return;
          }
          outputSink.add(chunk);
          received += chunk.length;
          if (contentLength > 0) {
            onProgress(received / contentLength);
          }
          if (cancelToken?.isCancelled ?? false) stop();
        },
        onDone: stop,
        onError: (Object error, StackTrace stackTrace) {
          if (!done.isCompleted) done.completeError(error, stackTrace);
        },
        cancelOnError: true,
      );

      // Stop promptly even when the network stalls between chunks.
      cancelToken?._addListener(stop);
      try {
        await done.future;
      } finally {
        cancelToken?._removeListener(stop);
      }

      if (cancelToken?.isCancelled ?? false) {
        throw const DownloadCancelledException();
      }

      await sink.close();
      sink = null;
      Logger().d('File downloaded successfully to: $filePath');
      return filePath;
    } on DownloadCancelledException {
      await sink?.close().catchError((_) {});
      if (filePath != null) {
        try {
          if (await File(filePath).exists()) {
            await File(filePath).delete();
          }
        } catch (_) {
          // Ignore cleanup failures for partial downloads.
        }
      }
      rethrow;
    } catch (e) {
      Logger().e('Error downloading file: $e');
      return null;
    } finally {
      client.close();
    }
  }

  static Future<void> downloadContent(String contentId, String url) async {
    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        final path = await getLocalPath();
        final file = File('$path/$contentId.json');
        await file.writeAsBytes(response.bodyBytes);
      }
    } catch (e) {
      throw Exception('Failed to download content: $e');
    }
  }

  static Future<String?> getContent(String contentId) async {
    try {
      final path = await getLocalPath();
      final file = File('$path/$contentId.json');
      if (await file.exists()) {
        return file.readAsString();
      }
      return null;
    } catch (e) {
      return null;
    }
  }
}
