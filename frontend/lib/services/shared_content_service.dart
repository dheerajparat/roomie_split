import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

enum SharedItemKind { image, pdf, text }

class SharedItem {
  final SharedItemKind kind;
  final String? filePath;
  final Uint8List? fileBytes;
  final String? fileName;
  final String? mimeType;
  final String? text;
  final int? sizeBytes;

  const SharedItem({
    required this.kind,
    this.filePath,
    this.fileBytes,
    this.fileName,
    this.mimeType,
    this.text,
    this.sizeBytes,
  });

  factory SharedItem.fromMap(Map<dynamic, dynamic> map) {
    final kindStr = (map['kind'] ?? 'image').toString().toLowerCase();
    final kind = switch (kindStr) {
      'pdf' => SharedItemKind.pdf,
      'text' => SharedItemKind.text,
      _ => SharedItemKind.image,
    };
    return SharedItem(
      kind: kind,
      filePath: map['filePath']?.toString(),
      fileBytes: _bytesFromMap(map['fileBytes']),
      fileName: map['fileName']?.toString(),
      mimeType: map['mimeType']?.toString(),
      text: map['text']?.toString(),
      sizeBytes: map['sizeBytes'] is int
          ? map['sizeBytes'] as int
          : int.tryParse('${map['sizeBytes']}'),
    );
  }

  static Uint8List? _bytesFromMap(dynamic value) {
    if (value is Uint8List) return value;
    if (value is List<int>) return Uint8List.fromList(value);
    return null;
  }
}

class SharedContentService extends GetxService with WidgetsBindingObserver {
  SharedContentService({this.enablePlatformChannels = true});

  static const _methodChannel = MethodChannel(
    'com.roomiesplit.roomie_split/share',
  );
  static const _eventChannel = EventChannel(
    'com.roomiesplit.roomie_split/share_events',
  );

  final bool enablePlatformChannels;
  final RxList<SharedItem> pendingQueue = <SharedItem>[].obs;
  StreamSubscription<dynamic>? _sub;

  void Function(List<SharedItem> items)? onItemsReceived;

  @override
  void onInit() {
    super.onInit();
    if (enablePlatformChannels) {
      WidgetsBinding.instance.addObserver(this);
      _initChannels();
    }
  }

  @override
  void onClose() {
    if (enablePlatformChannels) {
      WidgetsBinding.instance.removeObserver(this);
    }
    _sub?.cancel();
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      checkInitialSharedItems();
    }
  }

  Future<void> _initChannels() async {
    try {
      _sub = _eventChannel.receiveBroadcastStream().listen(
        (event) {
          _handleRawPayload(event);
        },
        onError: (_) {},
      );
    } catch (_) {
      // Unsupported platform or test binding.
    }

    await checkInitialSharedItems();
  }

  Future<void> checkInitialSharedItems() async {
    if (!enablePlatformChannels) return;
    try {
      final raw = await _methodChannel.invokeMethod<dynamic>(
        'getInitialSharedItems',
      );
      _handleRawPayload(raw);
    } catch (_) {
      // Ignore on unsupported platforms / test bindings.
    }
  }

  void _handleRawPayload(dynamic raw) {
    if (raw is! List || raw.isEmpty) return;
    final items = raw
        .whereType<Map<dynamic, dynamic>>()
        .map(SharedItem.fromMap)
        .toList();
    if (items.isNotEmpty) {
      enqueueItems(items);
    }
  }

  void enqueueItems(List<SharedItem> items) {
    if (items.isEmpty) return;
    pendingQueue.addAll(items);
    onItemsReceived?.call(items);
  }

  SharedItem? popNextItem() {
    if (pendingQueue.isEmpty) return null;
    return pendingQueue.removeAt(0);
  }

  void clearQueue() {
    pendingQueue.clear();
  }
}
