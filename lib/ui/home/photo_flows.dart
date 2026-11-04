import 'dart:io';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:camera_test_app/ui/inventory/inventory_adjust_page.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder, catalogPartImage;
import 'package:camera_test_app/ui/scan/photo_scan_page.dart';
import 'package:camera_test_app/ui/scan/scan_image_view.dart'
    show ImageSizeResolver, resolveDecodedImageSize;
import 'package:camera_test_app/ui/widgets/graphite_dialog.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

/// Opens the platform's real camera or gallery picker and returns the
/// chosen file's path (null when cancelled). A seam for tests.
typedef PhotoPicker = Future<String?> Function(ImageSource source);

Future<String?> pickPhotoWithImagePicker(ImageSource source) async {
  final picked = await ImagePicker().pickImage(source: source);
  return picked?.path;
}

/// What a photo analysis and its review talk to. The defaults are the real
/// detector and Supabase; tests replace them.
class PhotoScanDependencies {
  const PhotoScanDependencies({
    this.detector,
    this.scanRepository,
    this.imageSizeResolver = resolveDecodedImageSize,
  });

  final DetectorRequester? detector;
  final ScanRepository? scanRepository;
  final ImageSizeResolver imageSizeResolver;
}

enum _PhotoSource { camera, gallery }

enum AddPiecesAction { camera, gallery, manual, physicalSorter }

String _sourceName(_PhotoSource source) =>
    source == _PhotoSource.camera ? 'camera' : 'gallery';

ImageSource _imageSource(_PhotoSource source) =>
    source == _PhotoSource.camera ? ImageSource.camera : ImageSource.gallery;

/// «Escaneo rápido»: a centred dialog picks Cámara or Galería, the real
/// picker opens, and the photo is analyzed without touching the inventory.
Future<void> startQuickScan(
  BuildContext context, {
  PhotoPicker picker = pickPhotoWithImagePicker,
  CatalogRepository? catalogRepository,
  AuthUserSource? authUserSource,
  InventoryRepository? inventoryRepository,
  PhotoScanDependencies dependencies = const PhotoScanDependencies(),
}) async {
  final source = await showActionDialog<_PhotoSource>(
    context,
    title: 'Escaneo rápido',
    description: 'Busca construcciones con las piezas de una foto. Tu '
        'inventario no cambia.',
    options: const [
      ActionOption(
        value: _PhotoSource.camera,
        icon: Icons.photo_camera_outlined,
        label: 'Cámara',
        description: 'Toma una foto de tus piezas',
      ),
      ActionOption(
        value: _PhotoSource.gallery,
        icon: Icons.photo_library_outlined,
        label: 'Galería',
        description: 'Elige una foto que ya tengas',
      ),
    ],
  );
  if (source == null || !context.mounted) return;
  final path = await picker(_imageSource(source));
  if (path == null || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (context) => PhotoScanPage(
      image: File(path),
      source: _sourceName(source),
      purpose: PhotoScanPurpose.quickScan,
      catalogRepository: catalogRepository,
      authUserSource: authUserSource,
      inventoryRepository: inventoryRepository,
      detector: dependencies.detector,
      scanRepository: dependencies.scanRepository,
      imageSizeResolver: dependencies.imageSizeResolver,
    ),
  ));
}

/// The «Agregar piezas» dialog, in its fixed order. The physical sorter is
/// shown as a future access from this UI, disabled and without action.
Future<AddPiecesAction?> showAddPiecesDialog(BuildContext context) {
  return showActionDialog<AddPiecesAction>(
    context,
    title: 'Agregar piezas',
    description: 'Con una foto revisas cada pieza antes de agregarla.',
    options: const [
      ActionOption(
        value: AddPiecesAction.camera,
        icon: Icons.photo_camera_outlined,
        label: 'Cámara',
        description: 'Fotografía tus piezas y revísalas',
      ),
      ActionOption(
        value: AddPiecesAction.gallery,
        icon: Icons.photo_library_outlined,
        label: 'Galería',
        description: 'Usa una foto que ya tengas',
      ),
      ActionOption(
        value: AddPiecesAction.manual,
        icon: Icons.edit_note,
        label: 'Registro manual',
        description: 'Agrega o quita cantidades por número de pieza',
      ),
      ActionOption(
        value: AddPiecesAction.physicalSorter,
        icon: Icons.precision_manufacturing_outlined,
        label: 'Usar clasificador físico',
        description: 'Aún no disponible desde la app',
        badge: 'Futuro',
        enabled: false,
      ),
    ],
  );
}

/// «Agregar piezas»: camera and gallery lead to the inventory review with
/// explicit confirmation; manual registration is the existing adjustment.
/// Completes once the chosen flow is closed — for a photo, once its review
/// is closed, confirmed or not — so the caller can re-read.
Future<void> startAddPieces(
  BuildContext context, {
  required InventoryRepository inventoryRepository,
  required AuthUserSource authUserSource,
  PartImageBuilder partImageBuilder = catalogPartImage,
  Map<String, int>? currentQuantities,
  PhotoPicker picker = pickPhotoWithImagePicker,
  PhotoScanDependencies dependencies = const PhotoScanDependencies(),
}) async {
  final action = await showAddPiecesDialog(context);
  if (action == null || !context.mounted) return;

  if (authUserSource.currentUserId == null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
          content: Text('Inicia sesión para agregar piezas a tu inventario.')));
    Navigator.of(context, rootNavigator: true).pushNamed('/login');
    return;
  }

  switch (action) {
    case AddPiecesAction.camera:
    case AddPiecesAction.gallery:
      final source = action == AddPiecesAction.camera
          ? _PhotoSource.camera
          : _PhotoSource.gallery;
      final path = await picker(_imageSource(source));
      if (path == null || !context.mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (context) => PhotoScanPage(
          image: File(path),
          source: _sourceName(source),
          purpose: PhotoScanPurpose.addToInventory,
          authUserSource: authUserSource,
          inventoryRepository: inventoryRepository,
          detector: dependencies.detector,
          scanRepository: dependencies.scanRepository,
          imageSizeResolver: dependencies.imageSizeResolver,
        ),
      ));
    case AddPiecesAction.manual:
      await openInventoryAdjustment(
        context,
        repository: inventoryRepository,
        authUserSource: authUserSource,
        partImageBuilder: partImageBuilder,
        currentQuantities: currentQuantities,
      );
    case AddPiecesAction.physicalSorter:
      return;
  }
}
