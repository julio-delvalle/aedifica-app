import 'dart:async';

import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:flutter/material.dart';

/// Picks an existing catalog part by part_number (public.parts via
/// [InventoryRepository.searchParts]). Pops with the chosen [CatalogPart],
/// or null if the user goes back.
class PartPickerPage extends StatefulWidget {
  const PartPickerPage({
    super.key,
    required this.repository,
    this.title = 'Elegir pieza',
    this.searchDebounce = const Duration(milliseconds: 300),
  });

  final InventoryRepository repository;
  final String title;
  final Duration searchDebounce;

  @override
  State<PartPickerPage> createState() => _PartPickerPageState();
}

enum _SearchState { idle, loading, ready, error }

class _PartPickerPageState extends State<PartPickerPage> {
  Timer? _timer;
  int _searchId = 0;
  String _query = '';
  _SearchState _state = _SearchState.idle;
  List<CatalogPart> _results = const [];

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _onChanged(String query) {
    _query = query;
    _timer?.cancel();
    _searchId++;
    setState(() {
      if (query.trim().isEmpty) {
        _state = _SearchState.idle;
        _results = const [];
      } else {
        _state = _SearchState.loading;
        _timer = Timer(widget.searchDebounce, () => _search(query));
      }
    });
  }

  Future<void> _search(String query) async {
    final searchId = ++_searchId;
    setState(() => _state = _SearchState.loading);
    try {
      final results = await widget.repository.searchParts(query);
      if (!mounted || searchId != _searchId) return;
      setState(() {
        _results = results;
        _state = _SearchState.ready;
      });
    } catch (_) {
      if (!mounted || searchId != _searchId) return;
      setState(() => _state = _SearchState.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: TextField(
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Número de pieza',
                hintText: 'Por ejemplo, 3001',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
            ),
          ),
          Expanded(child: _buildResults()),
        ],
      ),
    );
  }

  Widget _buildResults() {
    switch (_state) {
      case _SearchState.idle:
        return _hint('Busca una pieza del catálogo por su número.');
      case _SearchState.loading:
        return const Center(child: CircularProgressIndicator());
      case _SearchState.error:
        return _hint(
          'No se pudo buscar en el catálogo. Revisa tu conexión.',
          action: ElevatedButton(
            onPressed: () => _search(_query),
            child: const Text('Reintentar'),
          ),
        );
      case _SearchState.ready:
        if (_results.isEmpty) {
          return _hint(
            'Ninguna pieza del catálogo coincide con "${_query.trim()}".',
          );
        }
        return ListView.separated(
          itemCount: _results.length,
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final part = _results[index];
            return ListTile(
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
              style: const TextStyle(color: Colors.grey),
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
