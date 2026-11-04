import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/detector_client.dart';
import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:camera_test_app/ui/home/scan_session_guard.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_controller.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_page.dart'
    show catalogBuildCover;
import 'package:camera_test_app/ui/legoModelDetail/lego_model_detail_page.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/scan/scan_image_view.dart'
    show ImageSizeResolver, resolveDecodedImageSize;
import 'package:camera_test_app/ui/scan/scan_review_page.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/coverage_indicator.dart';
import 'package:camera_test_app/ui/widgets/graphite_widgets.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img_lib;

/// What the photo is for.
enum PhotoScanPurpose {
  /// «Escaneo rápido»: look for builds with the pieces of this photo. It is
  /// temporary: nothing is written and the inventory is never read as if it
  /// were the result.
  quickScan,

  /// «Agregar piezas»: detect the pieces and open the explicit review; only
  /// its confirmation adds anything to the inventory.
  addToInventory,
}

/// Sends a photo to the detector and returns its decoded JSON answer.
typedef DetectorRequester = Future<Object?> Function(Uint8List imageBytes);

/// Analyzes one photo with the detector (formerly CameraScreen, M2.4/M4).
///
/// For [PhotoScanPurpose.addToInventory] the page stays under the review it
/// opens and closes only when that review is closed, so whoever pushed this
/// page is resumed once the review (and any confirmation) is over.
class PhotoScanPage extends StatefulWidget {
  const PhotoScanPage({
    super.key,
    required this.image,
    required this.source,
    required this.purpose,
    this.catalogRepository,
    this.authUserSource,
    this.detector,
    this.scanRepository,
    this.inventoryRepository,
    this.imageSizeResolver = resolveDecodedImageSize,
  });

  final File image;

  /// 'camera' or 'gallery': where the photo came from (scan source).
  final String source;
  final PhotoScanPurpose purpose;

  /// Injected in tests; default to the Supabase-backed implementations.
  final CatalogRepository? catalogRepository;
  final AuthUserSource? authUserSource;

  /// Injected in tests; defaults to aedifica/13 on Roboflow.
  final DetectorRequester? detector;

  /// Passed to the review; injected in tests.
  final ScanRepository? scanRepository;
  final InventoryRepository? inventoryRepository;
  final ImageSizeResolver imageSizeResolver;

  @override
  State<PhotoScanPage> createState() => _PhotoScanPageState();
}

class _PhotoScanPageState extends State<PhotoScanPage> {
  // Only the quick scan reads the catalog.
  CatalogRepository? _catalog;
  CatalogRepository get _catalogRepository =>
      _catalog ??= widget.catalogRepository ?? CatalogRepository();
  // Detector requests; closed with the screen.
  final http.Client _detectorClient = http.Client();
  // Ties each result to the auth session it was obtained in.
  late final ScanSessionGuard _sessionGuard;

  // One photo per page, so its generation never changes.
  static const int _photoGeneration = 0;

  bool _isLoading = false;
  bool _useAdvancedModel = false;

  // The last analysis, shown in the page.
  bool _analyzed = false;
  Map<String, int> _foundObjects = {};
  int _ignoredCount = 0;
  String? _notSavableReason;
  bool _offerSave = false;
  bool _sessionStillValid = false;
  ScanCaptureTicket? _ticket;
  DetectorResult? _savable;
  List<BuildEvaluation> _matches = const [];
  Map<String, String> _partNames = const {};
  String? _matchesError;

  static const String _sessionChangedMessage =
      'Este resultado se obtuvo con otra sesión o con otra foto. Vuelve a '
      'analizar la foto con tu sesión actual para guardarlo.';

  bool get _isQuick => widget.purpose == PhotoScanPurpose.quickScan;

  @override
  void initState() {
    super.initState();
    _sessionGuard = ScanSessionGuard(
        authUserSource: widget.authUserSource ?? AuthUserSource());
    _sessionGuard.start();
  }

  @override
  void dispose() {
    _sessionGuard.dispose();
    _detectorClient.close();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _analyze() {
    if (_isQuick && _useAdvancedModel) return _sendImageDoubleModel();
    return _sendImageOriginal();
  }

  // aedifica/13, the detector of record.
  Future<void> _sendImageOriginal() async {
    if (widget.detector == null && AppConfig.roboflowApiKey.isEmpty) {
      _showMessage(
          'Falta configurar ROBOFLOW_API_KEY para poder detectar piezas.');
      return;
    }

    final image = widget.image;
    // The session it runs in, fixed before any async work.
    final ticket = _sessionGuard.begin(photoGeneration: _photoGeneration);

    setState(() => _isLoading = true);

    try {
      final bytes = await image.readAsBytes();
      final img = img_lib.decodeImage(bytes);
      if (img == null) throw Exception('Failed to decode image');
      // Sent as is: no resizing, re-encoding or base64 (multipart body).
      debugPrint('Detector request: ${bytes.length} bytes');

      // aedifica/13 on Roboflow's serverless API. HTTP errors, timeouts and
      // unreadable answers throw DetectorRequestException (handled below).
      final responseData = widget.detector != null
          ? await widget.detector!(bytes)
          : await requestDetection(
              client: _detectorClient,
              apiKey: AppConfig.roboflowApiKey,
              imageBytes: bytes,
            );
      if (!mounted) return;

      // The body is not logged: only how many boxes came back.
      final rawPredictions =
          responseData is Map ? responseData['predictions'] : null;
      final predictionCount =
          rawPredictions is List ? rawPredictions.length : 0;
      debugPrint('Detector response: $predictionCount predictions');

      // Individual predictions for the review. The aggregated counts below
      // are computed exactly as before and don't depend on it.
      DetectorResult? savable;
      String? notSavableReason;
      try {
        savable = parseDetectorResponse(responseData);
      } on DetectorResponseException catch (error) {
        notSavableReason = error.message;
      }
      // Saving is offered only to a session that was signed in when the
      // analysis started, and only while that same session is current.
      final offerSave = ticket.userId != null;
      final sessionStillValid =
          _sessionGuard.canSave(ticket, photoGeneration: _photoGeneration);

      // Only the supported class_id/label pairs count, here and in the
      // build compatibility that follows; the rest is reported, not shown.
      final foundObjects = countDetectedClasses(responseData);
      final ignoredCount = predictionCount -
          foundObjects.values.fold<int>(0, (sum, n) => sum + n);

      if (!_isQuick) {
        if (offerSave &&
            sessionStillValid &&
            savable != null &&
            savable.predictions.isNotEmpty) {
          // Shown under the review until it closes; then this page closes
          // too, ending the «Agregar piezas» flow for whoever opened it.
          final reviewed = _openReview(ticket, savable);
          if (reviewed != null) {
            setState(() => _isLoading = false);
            await reviewed;
            if (mounted) Navigator.of(context).pop();
          }
          return;
        }
      }

      setState(() {
        _analyzed = true;
        _ticket = ticket;
        _savable = savable;
        _offerSave = offerSave;
        _sessionStillValid = sessionStillValid;
        _foundObjects = foundObjects;
        _ignoredCount = ignoredCount;
        _notSavableReason = !offerSave
            ? null
            : !sessionStillValid
                ? _sessionChangedMessage
                : notSavableReason;
      });
      if (_isQuick) await _loadMatches(foundObjects);
    } on DetectorRequestException catch (error) {
      // No URL, key or body in either the log or the message.
      debugPrint('Detector request failed: $error');
      _showMessage(error.message);
    } catch (e) {
      // Type only: an http ClientException's message includes the URI, and
      // with it the api_key.
      debugPrint('Detector request failed: ${e.runtimeType}');
      _showMessage('No se pudo analizar la foto.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// The previous two-model pipeline («modelo avanzado»), kept as it was.
  /// Its results are only used for the temporary quick scan.
  Future<void> _sendImageDoubleModel() async {
    if (AppConfig.roboflowApiKey.isEmpty) {
      _showMessage(
          'Falta configurar ROBOFLOW_API_KEY para poder detectar piezas.');
      return;
    }

    setState(() => _isLoading = true);

    try {
      final bytes = await widget.image.readAsBytes();
      final img = img_lib.decodeImage(bytes);
      if (img == null) throw Exception('Failed to decode image');

      final base64Image = base64Encode(bytes);
      const apiKey = AppConfig.roboflowApiKey;
      const workspace = 'lego-brick-detector-xvqkq';
      const modelVersion = '2';

      final uri =
          Uri.parse('https://detect.roboflow.com/$workspace/$modelVersion')
              .replace(queryParameters: {
        'api_key': apiKey,
        'confidence': '0.3',
        'format': 'json'
      });

      final response = await http.post(
        uri,
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: base64Image,
      );

      if (response.statusCode != 200) {
        // Status only: the body may echo request details.
        debugPrint('Detector request failed: HTTP ${response.statusCode}');
        _showMessage('No se pudo analizar la foto.');
        return;
      }

      // The response body is not logged.
      final responseData = jsonDecode(response.body);
      final predictions =
          List<Map<String, dynamic>>.from(responseData['predictions'] ?? []);
      final foundObjectsModel4 = <String, int>{};

      for (final prediction in predictions) {
        final double x = prediction['x'];
        final double y = prediction['y'];
        final double width = prediction['width'];
        final double height = prediction['height'];

        // 10% margin around each box, clamped to the image.
        final marginWidth = width * 0.1;
        final marginHeight = height * 0.1;
        final left =
            (x - (width / 2) - marginWidth).clamp(0.0, img.width.toDouble());
        final top =
            (y - (height / 2) - marginHeight).clamp(0.0, img.height.toDouble());
        final right =
            (x + (width / 2) + marginWidth).clamp(0.0, img.width.toDouble());
        final bottom =
            (y + (height / 2) + marginHeight).clamp(0.0, img.height.toDouble());

        final croppedImage = img_lib.copyCrop(img,
            x: left.toInt(),
            y: top.toInt(),
            width: (right - left).toInt(),
            height: (bottom - top).toInt());

        final base64CroppedImage =
            base64Encode(img_lib.encodeJpg(croppedImage));

        const workspaceAedifica = 'aedifica';
        const modelVersionAedifica = '3';
        final uri4 = Uri.parse(
                'https://detect.roboflow.com/$workspaceAedifica/$modelVersionAedifica')
            .replace(queryParameters: {
          'api_key': apiKey,
          'confidence': '0.7',
          'format': 'json'
        });

        final croppedResponse = await http.post(
          uri4,
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          body: base64CroppedImage,
        );

        if (croppedResponse.statusCode == 200) {
          final croppedResponseData = jsonDecode(croppedResponse.body);
          final List<dynamic> predictionsModel4 =
              croppedResponseData['predictions'] ?? [];
          if (predictionsModel4.isNotEmpty) {
            final predictedClass = predictionsModel4[0]['class'].toString();
            foundObjectsModel4[predictedClass] =
                (foundObjectsModel4[predictedClass] ?? 0) + 1;
          }
        } else {
          debugPrint(
              'Error from aedifica model: HTTP ${croppedResponse.statusCode}');
        }
      }

      if (!mounted) return;
      setState(() {
        _analyzed = true;
        _ticket = null;
        _savable = null;
        _offerSave = false;
        _sessionStillValid = false;
        _foundObjects = foundObjectsModel4;
        _ignoredCount = 0;
        _notSavableReason = null;
      });
      await _loadMatches(foundObjectsModel4);
    } catch (e) {
      // Type only: an http ClientException's message includes the URI, and
      // with it the api_key.
      debugPrint('Detector request failed: ${e.runtimeType}');
      _showMessage('No se pudo analizar la foto.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Every catalog build evaluated with the pieces of this photo only, by
  /// the same engine as «Con mis piezas». Nothing is read from or written
  /// to the inventory.
  Future<void> _loadMatches(Map<String, int> foundObjects) async {
    try {
      final builds = await _catalogRepository.listBuilds();
      if (!mounted) return;
      final names = <String, String>{};
      for (final build in builds) {
        for (final requirement in build.requirements) {
          if (requirement.name.trim().isNotEmpty) {
            names.putIfAbsent(requirement.partNumber, () => requirement.name);
          }
        }
      }
      final ranked = rankEvaluations([
        for (final build in builds) BuildEvaluation.of(build, foundObjects),
      ]);
      setState(() {
        _partNames = names;
        _matchesError = null;
        _matches = foundObjects.isEmpty
            ? const []
            : [
                ...ranked[BuildCategory.buildable]!,
                ...ranked[BuildCategory.partial]!,
              ];
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _matches = const [];
        _matchesError = 'No se pudo cargar el catálogo de construcciones.';
      });
    }
  }

  /// Opens the review of [result] as a new draft owned by the session in
  /// [ticket], if that session is still current. The draft (and its scan
  /// id) is created here, once, on an explicit action; nothing is written
  /// just because a photo was analyzed.
  /// Opens the review of [result] as a new draft owned by the session in
  /// [ticket], if that session is still current, and returns the review
  /// route's Future (completed when the review closes). The draft (and its
  /// scan id) is created here, once, on an explicit action; nothing is
  /// written just because a photo was analyzed.
  Future<void>? _openReview(ScanCaptureTicket ticket, DetectorResult result) {
    if (!mounted) return null;
    final draft = _sessionGuard.draftFor(
      ticket,
      photoGeneration: _photoGeneration,
      result: result,
      source: widget.source,
      image: FileImage(widget.image),
    );
    if (draft == null) {
      _showMessage(_sessionChangedMessage);
      return null;
    }
    return Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => ScanReviewPage(
        draft: draft,
        scanRepository: widget.scanRepository,
        inventoryRepository: widget.inventoryRepository,
        authUserSource: widget.authUserSource,
        imageSizeResolver: widget.imageSizeResolver,
      ),
    ));
  }

  void _openBuild(BuildEvaluation evaluation) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => LegoModelDetailPage(
        legoBuild: LegoBuild.fromCatalogBuild(evaluation.build),
        photoPieces: Map.unmodifiable(_foundObjects),
        catalogRepository: _catalogRepository,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isQuick ? 'Escaneo rápido' : 'Agregar piezas'),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: GraphiteSpacing.xxl),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page,
                  GraphiteSpacing.l, GraphiteSpacing.page, 0),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(GraphiteRadius.card),
                child: ColoredBox(
                  color: g.imageBackground,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                    ),
                    child: Image.file(widget.image, fit: BoxFit.contain),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page,
                  GraphiteSpacing.l, GraphiteSpacing.page, 0),
              child: Text(
                _isQuick
                    ? 'Buscaremos construcciones con las piezas de esta foto. '
                        'Tu inventario no cambia.'
                    : 'Detectaremos las piezas de la foto. Podrás revisar '
                        'cada una antes de agregarla a tu inventario.',
                style: textTheme.bodyMedium?.copyWith(color: g.textSecondary),
              ),
            ),
            if (_isQuick)
              SwitchListTile(
                title: const Text('Usar modelo avanzado (más lento)'),
                value: _useAdvancedModel,
                onChanged: _isLoading
                    ? null
                    : (value) => setState(() => _useAdvancedModel = value),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page,
                  GraphiteSpacing.s, GraphiteSpacing.page, 0),
              child: FilledButton.icon(
                onPressed: _isLoading ? null : _analyze,
                icon: _isLoading
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.search),
                label: Text(_isLoading
                    ? 'Analizando…'
                    : _isQuick
                        ? (_analyzed
                            ? 'Volver a buscar'
                            : 'Buscar construcciones')
                        : (_analyzed
                            ? 'Volver a analizar'
                            : 'Analizar piezas')),
              ),
            ),
            if (_analyzed) ..._buildResults(context),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildResults(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final g = GraphiteColors.of(context);
    final ticket = _ticket;
    final savable = _savable;
    final canReview = ticket != null &&
        _sessionStillValid &&
        savable != null &&
        savable.predictions.isNotEmpty;

    return [
      const SectionTitle('Piezas en esta foto'),
      if (_foundObjects.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: GraphiteSpacing.page, vertical: GraphiteSpacing.s),
          child: Text(_ignoredCount > 0
              ? 'No se reconocieron piezas.'
              : 'No se detectaron piezas.'),
        ),
      for (final entry in _foundObjects.entries)
        Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: GraphiteSpacing.page, vertical: 4),
          child: Row(
            children: [
              ImageTile(
                size: 48,
                child: CachedNetworkImage(
                  imageUrl: AppConfig.catalogAssetUrl('parts/${entry.key}.png'),
                  fit: BoxFit.contain,
                  errorWidget: (context, url, error) =>
                      const Icon(Icons.extension),
                ),
              ),
              const SizedBox(width: GraphiteSpacing.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(partDisplayName(_partNames[entry.key], entry.key),
                        style: textTheme.titleMedium),
                    Text('Ref. ${entry.key}', style: textTheme.bodySmall),
                  ],
                ),
              ),
              Text('×${entry.value}', style: textTheme.titleLarge),
            ],
          ),
        ),
      if (_ignoredCount > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(
              GraphiteSpacing.page, GraphiteSpacing.s, GraphiteSpacing.page, 0),
          child: Text(
            _ignoredCount == 1
                ? '1 detección no corresponde a una pieza reconocida y no se '
                    'cuenta.'
                : '$_ignoredCount detecciones no corresponden a una pieza '
                    'reconocida y no se cuentan.',
            style: textTheme.bodySmall,
          ),
        ),
      if (_notSavableReason != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(
              GraphiteSpacing.page, GraphiteSpacing.s, GraphiteSpacing.page, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline,
                  size: 18, color: Theme.of(context).colorScheme.error),
              const SizedBox(width: GraphiteSpacing.s),
              Expanded(
                child: Text(
                  _notSavableReason!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ),
        ),
      if (!_isQuick && !_offerSave)
        Padding(
          padding: const EdgeInsets.fromLTRB(
              GraphiteSpacing.page, GraphiteSpacing.s, GraphiteSpacing.page, 0),
          child: Text('Inicia sesión para agregar piezas a tu inventario.',
              style: textTheme.bodyMedium),
        ),
      if (_isQuick) ...[
        const SectionTitle('Con las piezas de esta foto'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: GraphiteSpacing.page),
          child: Text(
            'Cobertura calculada solo con esta foto, no con tu inventario.',
            style: textTheme.bodySmall,
          ),
        ),
        if (_matchesError != null)
          Padding(
            padding: const EdgeInsets.all(GraphiteSpacing.page),
            child: Text(_matchesError!),
          )
        else if (_matches.isEmpty)
          Padding(
            padding: const EdgeInsets.all(GraphiteSpacing.page),
            child: Text(
              'No se encontraron modelos que se puedan construir con las '
              'piezas encontradas.',
              style: textTheme.bodyMedium?.copyWith(color: g.textSecondary),
            ),
          )
        else
          for (final evaluation in _matches)
            InkWell(
              key: ValueKey('photo-match-${evaluation.build.id}'),
              onTap: () => _openBuild(evaluation),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: GraphiteSpacing.page,
                    vertical: GraphiteSpacing.s),
                child: Row(
                  children: [
                    ImageTile(
                      size: 64,
                      child: catalogBuildCover(
                          context, evaluation.build.coverImagePath),
                    ),
                    const SizedBox(width: GraphiteSpacing.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(evaluation.build.name,
                              style: textTheme.titleMedium),
                          const SizedBox(height: GraphiteSpacing.xs),
                          CoverageIndicator(result: evaluation.result),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
            ),
        // The explicit way to keep these pieces: the review, which only adds
        // them on its own confirmation.
        if (_offerSave)
          Padding(
            padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page,
                GraphiteSpacing.xl, GraphiteSpacing.page, 0),
            child: OutlinedButton.icon(
              onPressed: canReview ? () => _openReview(ticket, savable) : null,
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('Revisar y agregar al inventario'),
            ),
          ),
      ],
    ];
  }
}

// Funcion para parsear el JSON de la respuesta de la API: cantidad por pieza
// detectada (flujo rápido). Only predictions whose class_id and label form
// one of the [detectorTaxonomy] pairs count; mismatched pairs and malformed
// entries are skipped (the quick scan is temporary and never written; the
// persisted flow refuses such a response instead of saving part of it).
Map<String, int> countDetectedClasses(Object? responseData) {
  final pieceCount = <String, int>{};
  final predictions = responseData is Map ? responseData['predictions'] : null;
  if (predictions is! List) return pieceCount;

  for (final prediction in predictions) {
    if (prediction is! Map) continue;
    final classId = prediction['class_id'];
    final label = prediction['class'];
    if (classId is! num ||
        !classId.isFinite ||
        classId != classId.truncate() ||
        label is! String) {
      continue;
    }
    final part = detectorTaxonomy[classId.toInt()];
    if (part == null || part != label) continue;
    pieceCount[part] = (pieceCount[part] ?? 0) + 1;
  }

  return pieceCount;
}
