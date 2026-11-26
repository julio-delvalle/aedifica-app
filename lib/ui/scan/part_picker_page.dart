import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder, catalogPartImage;
import 'package:flutter/material.dart';

/// Picks an existing catalog part. Opens with the whole catalog
/// (public.parts via [InventoryRepository.listCatalogParts]), each part
/// with its photo; the search box filters it by number or name. Pops with
/// the chosen [CatalogPart], or null if the user goes back.
class PartPickerPage extends StatefulWidget {
  const PartPickerPage({
    super.key,
    required this.repository,
    this.title = 'Elegir pieza',
    this.partImageBuilder = catalogPartImage,
  });

  final InventoryRepository repository;
  final String title;
  final PartImageBuilder partImageBuilder;

  @override
  State<PartPickerPage> createState() => _PartPickerPageState();
}

/// The parts of [parts] whose number or name contains [query], ignoring
/// case and spaces ("brick 2x4" finds "Brick 2 x 4"). An exact part number
/// comes first, then numbers that start with the query, then the rest, each
/// group in catalog order. A blank query keeps every part.
List<CatalogPart> filterCatalogParts(List<CatalogPart> parts, String query) {
  String normalize(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  final q = normalize(query);
  if (q.isEmpty) return parts;

  final exact = <CatalogPart>[];
  final prefix = <CatalogPart>[];
  final rest = <CatalogPart>[];
  for (final part in parts) {
    final number = normalize(part.partNumber);
    final name = normalize(part.name ?? '');
    if (number == q) {
      exact.add(part);
    } else if (number.startsWith(q)) {
      prefix.add(part);
    } else if (number.contains(q) || name.contains(q)) {
      rest.add(part);
    }
  }
  return [...exact, ...prefix, ...rest];
}

enum _CatalogState { loading, ready, error }

class _PartPickerPageState extends State<PartPickerPage> {
  final TextEditingController _search = TextEditingController();
  _CatalogState _state = _CatalogState.loading;
  List<CatalogPart> _catalog = const [];
  int _loadId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final loadId = ++_loadId;
    setState(() => _state = _CatalogState.loading);
    try {
      final parts = await widget.repository.listCatalogParts();
      if (!mounted || loadId != _loadId) return;
      setState(() {
        _catalog = parts;
        _state = _CatalogState.ready;
      });
    } catch (_) {
      if (!mounted || loadId != _loadId) return;
      setState(() => _state = _CatalogState.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(
                labelText: 'Buscar pieza',
                hintText: 'Número o nombre, por ejemplo 3001 o Brick',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Borrar búsqueda',
                        icon: const Icon(Icons.clear),
                        onPressed: () => setState(_search.clear),
                      ),
                border: const OutlineInputBorder(),
              ),
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
            ),
          ),
          Expanded(child: _buildResults()),
        ],
      ),
    );
  }

  Widget _buildResults() {
    switch (_state) {
      case _CatalogState.loading:
        return const Center(child: CircularProgressIndicator());
      case _CatalogState.error:
        return _hint(
          'No se pudo cargar el catálogo. Revisa tu conexión.',
          action: ElevatedButton(
            onPressed: _load,
            child: const Text('Reintentar'),
          ),
        );
      case _CatalogState.ready:
        if (_catalog.isEmpty) {
          return _hint('El catálogo no tiene piezas.');
        }
        final query = _search.text.trim();
        final results = filterCatalogParts(_catalog, query);
        if (results.isEmpty) {
          return _hint('Ninguna pieza del catálogo coincide con "$query".');
        }
        final truncated = _catalog.length >= InventoryRepository.catalogLimit;
        return ListView.separated(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: results.length + (truncated ? 1 : 0),
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemBuilder: (context, index) {
            if (index == results.length) {
              return _hint('Se muestran las primeras '
                  '${InventoryRepository.catalogLimit} piezas del catálogo.');
            }
            final part = results[index];
            return ListTile(
              key: ValueKey('catalog-part-${part.partNumber}'),
              leading: SizedBox(
                width: 48,
                height: 48,
                child: widget.partImageBuilder(context, part.imagePath),
              ),
              title: Text(part.name ?? 'Nombre no disponible'),
              subtitle: Text('Pieza ${part.partNumber}'),
              onTap: () => Navigator.of(context).pop(part),
            );
          },
        );
    }
  }

  Widget _hint(String message, {Widget? action}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            if (action != null) ...[
              const SizedBox(height: 16),
              action,
            ],
          ],
        ),
      ),
    );
  }
}
