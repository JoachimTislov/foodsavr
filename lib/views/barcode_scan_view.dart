import 'dart:async';

import 'package:camera/camera.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:core/core.dart';
import 'package:go_router/go_router.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';

import '../constants/material3_config.dart';
import '../controllers/multi_scan_controller.dart';
import '../controllers/collection_preferences_controller.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../services/scan_stock_service.dart';
import '../widgets/product/multi_scan_panel.dart';
import 'product_form_view.dart';
import '../service_locator.dart';
import '../services/barcode_scanner_service.dart';
import '../services/camera_permission_service.dart';
import '../utils/barcode_validator.dart';
import '../utils/barcode_scan_action.dart';
import '../utils/product_add_helper.dart';
import '../widgets/product/barcode_scanner_overlay.dart';
import '../widgets/product/camera_permission_card.dart';
import '../widgets/product/product_lookup_panel.dart';
import '../widgets/product/web_barcode_scanner.dart';
import 'stock_lookup_view.dart';
import '../controllers/pwa_install_controller.dart';
import '../interfaces/i_auth_service.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../services/feature_module_registry.dart';
import '../services/feature_module_resolver.dart';

class BarcodeScanView extends StatefulWidget {
  const BarcodeScanView({
    super.key,
    this.collectionId,
    this.allowSeveral = true,
    this.webScannerBuilder,
  });
  final String? collectionId;
  final bool allowSeveral;
  @visibleForTesting
  final Widget Function(
    ValueChanged<List<String?>> onBarcodes,
    ValueChanged<CameraAccessStatus> onError,
  )?
  webScannerBuilder;

  @override
  State<BarcodeScanView> createState() => _BarcodeScanViewState();
}

class _BarcodeScanViewState extends State<BarcodeScanView>
    with WidgetsBindingObserver {
  static const _manualFormWidth = 560.0;
  static const _torchHintAfter = Duration(seconds: 4);
  static const _focusHintAfter = Duration(seconds: 8);
  static const _manualHintAfter = Duration(seconds: 12);

  late final CameraPermissionService _access = getIt<CameraPermissionService>();
  final _lookupFocus = FocusNode();
  CameraController? _cameraController;
  BarcodeScannerService? _barcodeScannerService;
  Future<void> _cameraTask = Future<void>.value();
  Future<void>? _frameTask;
  int _cameraRevision = 0;
  bool _cameraLoading = false;
  CameraAccessStatus? _failure;

  /// The barcode the camera read last; it is looked up below the preview.
  String? _scannedBarcode;
  bool _notProductCode = false;
  bool _suspended = false;
  bool _manualMode = false;
  bool _multipleBarcodesDetected = false;
  bool _previousFrameEmpty = false;
  bool _isFlashOn = false;

  /// Whether the browser scanner is showing; it owns the camera itself.
  bool _webScanning = false;
  bool _submitted = false;
  MultiScanController? _multi;

  /// Decode-gap guidance: 0 = none, 1 = torch, 2 = focus, 3 = manual entry.
  /// The stage advances with each silent second the periodic timer observes.
  Timer? _decodeGapTimer;
  int _decodeGapTicks = 0;
  int _decodeGapStage = 0;

  Future<void> _finishSeveral() async {
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory) ||
        !FeatureModuleScope.isEnabled(context, FeatureModuleIds.barcodeScan)) {
      return;
    }
    final multi = _multi!;
    try {
      final id =
          widget.collectionId ??
          await getIt<CollectionPreferencesController>()
              .resolveDefaultInventoryId();
      if (!mounted) return;
      final result = await multi.finish(
        id,
        (draft) async =>
            mounted &&
            await ProductFormView.show(
                  context,
                  prefill: draft,
                  collectionId: id,
                ) ==
                true,
      );
      if (!mounted) return;
      if (result.isComplete) {
        if (context.canPop()) {
          context.pop(true);
        } else {
          context.go('/dashboard');
        }
      } else if (result.failures.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'batchExpiry.partialSave'.tr(
                namedArgs: {
                  'saved': result.savedCount.toString(),
                  'total': result.totalCount.toString(),
                  'barcodes': result.failures.map((f) => f.barcode).join(', '),
                },
              ),
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('batchExpiry.saveError'.tr())));
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updateCamera(start: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopDecodeGapTimer();
    _updateCamera(start: false);
    _multi?.dispose();
    _lookupFocus.dispose();
    final scanner = _barcodeScannerService;
    if (scanner != null) {
      unawaited(_closeScanner(scanner));
    }
    super.dispose();
  }

  Future<void> _closeScanner(BarcodeScannerService scanner) async {
    await _frameTask;
    try {
      await scanner.close();
    } catch (error) {
      debugPrint('Could not close barcode scanner: $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_manualMode || _submitted) return;
    // A camera that is still starting is left alone: the permission prompt
    // itself makes the app inactive.
    if (state != AppLifecycleState.resumed) {
      if (_cameraController == null) return;
      _suspended = true;
      setState(() => _updateCamera(start: false));
    } else if (_suspended) {
      _suspended = false;
      setState(() => _updateCamera(start: true));
    }
  }

  void _updateCamera({required bool start}) {
    final revision = ++_cameraRevision;
    final previous = _cameraController;
    _cameraController = null;
    _webScanning = false;
    _cameraLoading = start && BarcodeScannerService.supportsLiveScanning;
    _isFlashOn = false;
    _multipleBarcodesDetected = false;
    _stopDecodeGapTimer();

    // Finish disposing the previous camera before starting another session.
    _cameraTask = _cameraTask.then((_) async {
      await _disposeCamera(previous);
      if (start && _isCurrentCameraRequest(revision)) {
        await _initializeCamera(revision);
      }
    });
  }

  bool _isCurrentCameraRequest(int revision) =>
      mounted && revision == _cameraRevision && !_submitted;

  Future<void> _disposeCamera(CameraController? camera) async {
    if (camera == null) return;
    try {
      try {
        if (camera.value.isStreamingImages) await camera.stopImageStream();
      } finally {
        await camera.dispose();
      }
    } catch (error) {
      debugPrint('Could not release barcode camera: $error');
    }
  }

  Future<void> _initializeCamera(int revision) async {
    CameraController? pending;
    try {
      if (BarcodeScannerService.supportsWebScanning) {
        await _startWebScanner(revision);
        return;
      }
      if (!await _access.isEnabled() ||
          !BarcodeScannerService.supportsCameraScanning) {
        final blocker = await _access.scanBlocker();
        if (_isCurrentCameraRequest(revision)) _showCameraFallback(blocker);
        return;
      }
      final camera = await BarcodeScannerService.findCamera();
      if (!_isCurrentCameraRequest(revision)) return;
      if (camera == null) {
        _showCameraFallback(CameraAccessStatus.noCamera);
        return;
      }

      pending = CameraController(
        camera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: defaultTargetPlatform == TargetPlatform.iOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.nv21,
      );
      await pending.initialize();
      if (!_isCurrentCameraRequest(revision)) return;
      if (!pending.supportsImageStreaming()) {
        _showCameraFallback(CameraAccessStatus.unsupported);
        return;
      }
      _barcodeScannerService ??= getIt<BarcodeScannerService>();
      await pending.startImageStream(_onCameraImage);
      if (!_isCurrentCameraRequest(revision)) return;
      setState(() {
        _cameraController = pending;
        _cameraLoading = false;
      });
      _startDecodeGapTimer();
      pending = null;
      await _access.record(CameraAccessStatus.granted);
    } catch (error) {
      debugPrint('Could not start barcode camera: $error');
      final status = CameraPermissionService.classifyError(error);
      await _access.record(status);
      if (_isCurrentCameraRequest(revision)) _showCameraFallback(status);
    } finally {
      await _disposeCamera(pending);
    }
  }

  Future<void> _startWebScanner(int revision) async {
    final status = await _access.check();
    if (!_isCurrentCameraRequest(revision)) return;
    if (status.isFailure) {
      _showCameraFallback(status);
      return;
    }
    // The scanner asks for the camera itself, so the browser prompts once.
    setState(() {
      _webScanning = true;
      _cameraLoading = false;
    });
    _startDecodeGapTimer();
  }

  void _onWebError(CameraAccessStatus status) {
    if (!_webScanning || _submitted) return;
    unawaited(_access.record(status));
    _showCameraFallback(status);
  }

  void _showCameraFallback(CameraAccessStatus status) {
    setState(() {
      _failure = status;
      _updateCamera(start: false);
    });
  }

  Future<void> _retryCamera() async {
    BarcodeScannerService.refreshCameraDetection();
    if (BarcodeScannerService.supportsWebScanning) {
      final status = await _access.request();
      if (!mounted) return;
      if (status.isFailure) {
        setState(() => _failure = status);
        return;
      }
    } else if (!BarcodeScannerService.supportsCameraScanning) {
      final blocker = await _access.scanBlocker(ask: true);
      if (mounted) setState(() => _failure = blocker);
      return;
    }
    setState(() {
      _failure = null;
      _manualMode = false;
      _scannedBarcode = null;
      _updateCamera(start: true);
    });
  }

  Future<void> _enableAndRetry() async {
    await _access.enable();
    if (mounted) await _retryCamera();
  }

  Future<void> _toggleFlash() async {
    final camera = _cameraController;
    if (camera == null) return;
    final enableFlash = !_isFlashOn;
    try {
      await camera.setFlashMode(enableFlash ? FlashMode.torch : FlashMode.off);
      if (mounted && identical(camera, _cameraController)) {
        setState(() => _isFlashOn = enableFlash);
        _checkDecodeGap();
      }
    } catch (error) {
      debugPrint('Could not toggle barcode camera flash: $error');
    }
  }

  void _startDecodeGapTimer() {
    _decodeGapTimer?.cancel();
    _decodeGapTicks = 0;
    _decodeGapStage = 0;
    _decodeGapTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _onDecodeGapTick(),
    );
  }

  void _stopDecodeGapTimer() {
    _decodeGapTimer?.cancel();
    _decodeGapTimer = null;
    _decodeGapTicks = 0;
    _decodeGapStage = 0;
  }

  void _onDecodeGapTick() {
    if (!mounted || _submitted) return;
    _decodeGapTicks++;
    _checkDecodeGap();
  }

  void _checkDecodeGap() {
    if (!mounted || _submitted) return;
    var stage = 0;
    if (_decodeGapTicks >= _manualHintAfter.inSeconds) {
      stage = 3;
    } else if (_decodeGapTicks >= _focusHintAfter.inSeconds) {
      stage = 2;
    } else if (_decodeGapTicks >= _torchHintAfter.inSeconds && !_isFlashOn) {
      stage = 1;
    }
    if (stage != _decodeGapStage) {
      setState(() => _decodeGapStage = stage);
    }
  }

  void _enterManualMode() {
    setState(() {
      _manualMode = true;
      _scannedBarcode = null;
      _notProductCode = false;
      _updateCamera(start: false);
    });
  }

  Future<void> _submit(Object result) async {
    if (_submitted) return;
    _submitted = true;
    if (context.canPop()) {
      context.pop(result);
      return;
    }

    // A direct route has no caller waiting for the barcode.
    _enterManualMode();
    try {
      final added = await getIt<ProductAddHelper>().finishAddProductFlow(
        context,
        result,
      );
      if (added == true && mounted) context.go('/dashboard');
    } finally {
      if (mounted) setState(() => _submitted = false);
    }
  }

  /// Guidance shown over the preview when the decoder has been silent for a
  /// while: torch first (unless it is already on), then focus, then manual.
  Widget? _decodeGapHint() {
    if (_decodeGapStage == 0) return null;
    final label = switch (_decodeGapStage) {
      1 => 'batchExpiry.scanTorchHint'.tr(),
      2 => 'batchExpiry.scanFocusHint'.tr(),
      _ => 'batchExpiry.scanManualHint'.tr(),
    };
    return Positioned(
      left: 0,
      right: 0,
      bottom: Material3Config.spacing16,
      child: Center(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Material3Config.spacing16,
              vertical: Material3Config.spacing8,
            ),
            child: Text(label, textAlign: TextAlign.center),
          ),
        ),
      ),
    );
  }

  /// The lookup for typed input, or for the [scanned] barcode. A barcode that
  /// nobody knows keeps the user here to try again.
  ProductLookupPanel _lookupPanel(String? scanned) => ProductLookupPanel(
    key: ValueKey(scanned),
    catalog: getIt<CatalogApi>(),
    authService: getIt<IAuthService>(),
    initialQuery: scanned,
    focusNode: scanned == null ? _lookupFocus : null,
    barcodeActionLabel: 'product.useBarcode'.tr(),
    keepBarcodeLabel: 'product.lookup.addWithBarcode'.tr(),
    onBarcodeMatched: _submit,
    onCandidate: _submit,
    onKeepBarcode: _submit,
  );

  @override
  Widget build(BuildContext context) {
    final camera = _cameraController;
    final scanning = camera != null || _webScanning;
    final scanned = _scannedBarcode;
    final decodeGapHint = _decodeGapHint();
    return Scaffold(
      appBar: AppBar(
        title: Text(scanning ? 'product.scanBarcode'.tr() : 'product.add'.tr()),
        actions: [
          if (widget.allowSeveral && scanning && _multi == null)
            TextButton(
              onPressed: () {
                final userId = getIt<IAuthService>().getUserId();
                if (userId != null) {
                  setState(
                    () => _multi = MultiScanController(
                      getIt<CatalogApi>(),
                      getIt<InventoryApi>(),
                      getIt<ScanStockService>(),
                      userId,
                      expiryTracking: FeatureModuleScope.isEnabled(
                        context,
                        FeatureModuleIds.expiryTracking,
                      ),
                      modules: getIt.isRegistered<FeatureModuleResolver>()
                          ? getIt<FeatureModuleResolver>()
                          : null,
                    ),
                  );
                }
              },
              child: Text('product.scanSeveral'.tr()),
            ),
          IconButton(
            icon: const Icon(Icons.inventory_2_outlined),
            tooltip: 'inventory.lookup.title'.tr(),
            onPressed: () => context.go(StockLookupView.path),
          ),
          if (camera != null)
            IconButton(
              icon: Icon(_isFlashOn ? Icons.flash_on : Icons.flash_off),
              tooltip: 'product.toggleScannerFlash'.tr(),
              onPressed: _toggleFlash,
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Fixed shares keep the preview visible when the panel is tall
            // (short landscape windows, large text); the panel scrolls.
            if (camera != null)
              Expanded(
                flex: 3,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(child: CameraPreview(camera)),
                    const BarcodeScannerOverlay(),
                    ?decodeGapHint,
                  ],
                ),
              )
            else if (_webScanning)
              Expanded(
                flex: 3,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    widget.webScannerBuilder?.call(_onBarcodes, _onWebError) ??
                        WebBarcodeScanner(
                          onBarcodes: _onBarcodes,
                          onError: _onWebError,
                        ),
                    ?decodeGapHint,
                  ],
                ),
              ),
            if (_multi case final multi?)
              Expanded(
                flex: 2,
                child: Column(
                  children: [
                    if (_failure case final failure?)
                      Flexible(
                        child: SingleChildScrollView(
                          child: CameraPermissionCard(
                            status: failure,
                            onRetry: _retryCamera,
                            onEnable: _enableAndRetry,
                          ),
                        ),
                      ),
                    Expanded(
                      child: MultiScanPanel(
                        controller: multi,
                        onDone: _finishSeveral,
                      ),
                    ),
                  ],
                ),
              )
            else
              Expanded(
                flex: scanning ? 2 : 1,
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(Material3Config.spacing24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: _manualFormWidth,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (scanning) ...[
                            Text(
                              _multipleBarcodesDetected
                                  ? 'product.scanSingleBarcodeHint'.tr()
                                  : _notProductCode
                                  ? 'product.notProductBarcode'.tr()
                                  : 'product.scanBarcodeHint'.tr(),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: Material3Config.spacing16),
                          ],
                          if (_cameraLoading) ...[
                            const LinearProgressIndicator(),
                            const SizedBox(height: Material3Config.spacing16),
                          ],
                          if (_failure case final failure?) ...[
                            CameraPermissionCard(
                              status: failure,
                              onRetry: _retryCamera,
                              onEnable: _enableAndRetry,
                              onFallback: _lookupFocus.requestFocus,
                              fallbackLabel: 'product.enterBarcodeManually'
                                  .tr(),
                              platformHint:
                                  getIt.isRegistered<PwaInstallController>()
                                  ? getIt<PwaInstallController>().platformHint
                                  : null,
                            ),
                            const SizedBox(height: Material3Config.spacing16),
                          ],
                          if (scanning && scanned != null) ...[
                            _lookupPanel(scanned),
                            const SizedBox(height: Material3Config.spacing16),
                          ],
                          if (scanning || _cameraLoading)
                            OutlinedButton.icon(
                              onPressed: _enterManualMode,
                              icon: const Icon(Icons.edit_outlined),
                              label: Text('product.enterBarcodeManually'.tr()),
                            )
                          else ...[
                            _lookupPanel(null),
                            if (_manualMode &&
                                _failure == null &&
                                BarcodeScannerService.supportsLiveScanning) ...[
                              const SizedBox(height: Material3Config.spacing8),
                              OutlinedButton.icon(
                                onPressed: _submitted ? null : _retryCamera,
                                icon: const Icon(Icons.qr_code_scanner),
                                label: Text('product.scanBarcode'.tr()),
                              ),
                            ],
                          ],
                          TextButton(
                            onPressed: _submitted
                                ? null
                                : () => _submit(
                                    BarcodeScanAction.addWithoutBarcode,
                                  ),
                            child: Text('product.addWithoutBarcode'.tr()),
                          ),
                          if (FeatureModuleScope.isEnabled(
                            context,
                            FeatureModuleIds.expiryTracking,
                          ))
                            TextButton.icon(
                              onPressed: _submitted
                                  ? null
                                  : () =>
                                        _submit(BarcodeScanAction.expiryFirst),
                              icon: const Icon(Icons.event_outlined),
                              label: Text('product.expiryFirst'.tr()),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _onCameraImage(CameraImage image) {
    final camera = _cameraController;
    if (camera == null || _frameTask != null || !mounted || _submitted) return;
    _frameTask = _processCameraImage(image, camera).whenComplete(() {
      _frameTask = null;
    });
  }

  Future<void> _processCameraImage(
    CameraImage image,
    CameraController camera,
  ) async {
    try {
      final inputImage = _toInputImage(image, camera.description);
      if (inputImage == null) return;

      final barcodes = await _barcodeScannerService!.processImage(inputImage);
      if (!mounted || !identical(camera, _cameraController) || _submitted) {
        return;
      }

      _onBarcodes([for (final barcode in barcodes) barcode.rawValue]);
    } catch (error) {
      debugPrint('Could not read barcode camera image: $error');
      if (mounted && identical(camera, _cameraController) && !_submitted) {
        _showCameraFallback(CameraAccessStatus.inUse);
      }
    }
  }

  /// Handles the raw values read from one frame, by either scanner.
  void _onBarcodes(List<String?> values) {
    if (!mounted || _submitted) return;
    final multipleBarcodes = values.length > 1;
    if (_multipleBarcodesDetected != multipleBarcodes) {
      setState(() => _multipleBarcodesDetected = multipleBarcodes);
    }
    // A decoder can briefly lose a code while the package is still in view.
    if (values.isEmpty && _previousFrameEmpty) _multi?.clearFrame();
    _previousFrameEmpty = values.isEmpty;

    final raw = values.singleOrNull;
    if (raw == null || raw.isEmpty) return;
    _decodeGapTicks = 0;
    if (_decodeGapStage != 0) {
      setState(() => _decodeGapStage = 0);
    }
    // A GS1 code names the product and, when printed, its expiry. Plain
    // EAN/UPC still goes through the lookup below as a barcode string.
    final gs1 = Gs1Code.parse(raw);
    if (_multi case final multi?) {
      final validated = BarcodeValidator.validate(raw);
      if (gs1 != null || validated.validity != BarcodeValidity.invalidFormat) {
        unawaited(
          multi.accept(
            gs1?.barcode ?? validated.barcode,
            context.locale.languageCode,
            printed: gs1?.bestExpiry,
          ),
        );
      }
      return;
    }
    if (gs1 != null) {
      if (_notProductCode) setState(() => _notProductCode = false);
      unawaited(HapticFeedback.vibrate());
      unawaited(SystemSound.play(SystemSoundType.click));
      unawaited(_submit(gs1));
      return;
    }
    final code = BarcodeValidator.validate(raw);
    final usable = code.validity != BarcodeValidity.invalidFormat;
    if (_notProductCode == usable) {
      setState(() => _notProductCode = !usable);
    }
    if (!usable || code.barcode == _scannedBarcode) return;
    unawaited(HapticFeedback.vibrate());
    unawaited(SystemSound.play(SystemSoundType.click));
    setState(() => _scannedBarcode = code.barcode);
  }

  InputImage? _toInputImage(CameraImage image, CameraDescription description) {
    if (image.planes.isEmpty) return null;

    final plane = image.planes.first;
    final bytes = plane.bytes;
    final inputImageFormat = InputImageFormatValue.fromRawValue(
      image.format.raw,
    );
    if (inputImageFormat == null) return null;

    final rotation = InputImageRotationValue.fromRawValue(
      description.sensorOrientation,
    );
    if (rotation == null) return null;

    return InputImage.fromBytes(
      bytes: Uint8List.fromList(bytes),
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: inputImageFormat,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
  }
}
