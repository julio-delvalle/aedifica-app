import 'package:camera_test_app/data/saved_models_repository.dart';
import 'package:camera_test_app/ui/saved/saved_models_controller.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/graphite_dialog.dart';
import 'package:flutter/material.dart';

/// Opens «Guardar en colección» for a model that is already saved in
/// «Todos los guardados». Choosing collections is optional: closing it in any way keeps
/// the model saved.
Future<void> showSaveToCollectionDialog(
  BuildContext context, {
  required SavedModelsController controller,
  required String buildId,
}) {
  return showGraphiteDialog<void>(
    context,
    builder: (context) =>
        SaveToCollectionDialog(controller: controller, buildId: buildId),
  );
}

enum _Step { selector, newCollection, confirmUnsave }

/// One dialog, three inner steps: the collection selector, the «Nueva
/// colección» form (which returns to the selector with the new collection
/// checked) and the confirmation to remove the model from «Guardados».
class SaveToCollectionDialog extends StatefulWidget {
  const SaveToCollectionDialog({
    super.key,
    required this.controller,
    required this.buildId,
  });

  final SavedModelsController controller;
  final String buildId;

  @override
  State<SaveToCollectionDialog> createState() => _SaveToCollectionDialogState();
}

class _SaveToCollectionDialogState extends State<SaveToCollectionDialog> {
  _Step _step = _Step.selector;
  final _nameController = TextEditingController();
  String? _nameError;
  String? _selectorError;
  bool _creating = false;
  bool _removing = false;

  /// The session this dialog was opened in; it closes if that ends. Taken
  /// in initState, before anything can change it.
  late final int _sessionEpoch;
  bool _closing = false;

  SavedModelsController get _controller => widget.controller;

  bool get _sameSession => _controller.sessionEpoch == _sessionEpoch;

  @override
  void initState() {
    super.initState();
    _sessionEpoch = _controller.sessionEpoch;
    _controller.addListener(_closeIfSessionChanged);
  }

  /// Another account (or none) is current now: nothing here belongs to it.
  void _closeIfSessionChanged() {
    if (_sameSession || _closing || !mounted) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  void dispose() {
    _controller.removeListener(_closeIfSessionChanged);
    _nameController.dispose();
    super.dispose();
  }

  String _messageOf(Object error) => switch (error) {
        SavedModelsUnavailableException e => e.message,
        SavedModelsException e => e.message,
        _ => 'No se pudo completar la operación. Inténtalo de nuevo.',
      };

  Future<void> _toggle(SavedCollection collection, bool member) async {
    if (!_sameSession) return;
    setState(() => _selectorError = null);
    try {
      await _controller.setMembership(
        buildId: widget.buildId,
        collectionId: collection.id,
        member: member,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _selectorError =
          'No se pudo actualizar «${collection.name}». ${_messageOf(error)}');
    }
  }

  Future<void> _create() async {
    if (!_sameSession) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = 'Escribe un nombre para la colección.');
      return;
    }
    if (_controller.snapshot.collections
        .any((c) => c.name.toLowerCase() == name.toLowerCase())) {
      setState(() => _nameError = 'Ya tienes una colección con ese nombre.');
      return;
    }
    setState(() {
      _creating = true;
      _nameError = null;
    });
    final SavedCollection created;
    try {
      created = await _controller.createCollection(name);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _nameError = _messageOf(error);
      });
      return;
    }
    // Never chain the membership for a session other than the creator's.
    if (!mounted || !_sameSession) return;
    String? membershipError;
    try {
      await _controller.setMembership(
        buildId: widget.buildId,
        collectionId: created.id,
        member: true,
      );
    } catch (error) {
      membershipError = 'Se creó «${created.name}», pero no se pudo agregar '
          'el modelo. ${_messageOf(error)}';
    }
    if (!mounted) return;
    _nameController.clear();
    setState(() {
      _creating = false;
      _step = _Step.selector;
      _selectorError = membershipError;
    });
  }

  /// Back and Cancel discard the draft: the next «Nueva colección» starts
  /// with an empty name and no error.
  void _leaveNewCollection() {
    _nameController.clear();
    setState(() {
      _step = _Step.selector;
      _nameError = null;
    });
  }

  Future<void> _requestUnsave() async {
    if (_controller.snapshot.collectionsOf(widget.buildId).isNotEmpty) {
      setState(() => _step = _Step.confirmUnsave);
      return;
    }
    await _unsave();
  }

  Future<void> _unsave() async {
    if (!_sameSession) return;
    setState(() {
      _removing = true;
      _selectorError = null;
    });
    try {
      await _controller.unsave(widget.buildId);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _removing = false;
        _step = _Step.selector;
        _selectorError = _messageOf(error);
      });
      return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Se quitó de Guardados.')));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => switch (_step) {
        _Step.selector => _buildSelector(context),
        _Step.newCollection => _buildNewCollection(context),
        _Step.confirmUnsave => _buildConfirmUnsave(context),
      },
    );
  }

  Widget _buildSelector(BuildContext context) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final snapshot = _controller.snapshot;
    final members = snapshot.collectionsOf(widget.buildId);
    final saved = snapshot.isSaved(widget.buildId);
    // Collections are only listed once they were read at least once.
    final loaded = _controller.status == SavedModelsStatus.ready;
    final reading = _controller.status == SavedModelsStatus.loading;

    return GraphiteDialogFrame(
      key: const ValueKey('save-to-collection'),
      title: 'Guardar en colección',
      description: saved
          ? 'Opcional. El modelo ya está en Todos los guardados.'
          : loaded
              ? 'Este modelo ya no está en Guardados.'
              : 'No se pudo comprobar si este modelo está en Guardados.',
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Listo'),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_controller.isDemo)
            Padding(
              padding: const EdgeInsets.only(bottom: GraphiteSpacing.m),
              child: Row(
                children: [
                  const StatusBadge(label: 'Demo'),
                  const SizedBox(width: GraphiteSpacing.s),
                  Expanded(
                    child: Text(
                      'Modo demostración: no se guarda en tu cuenta.',
                      style: textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          if (!loaded || _controller.refreshFailed)
            Padding(
              key: const ValueKey('saved-refresh-failed'),
              padding: const EdgeInsets.only(bottom: GraphiteSpacing.s),
              child: Row(
                children: [
                  Icon(Icons.sync_problem, size: 18, color: g.textSecondary),
                  const SizedBox(width: GraphiteSpacing.s),
                  Expanded(
                    child: Text(
                      reading
                          ? 'Cargando tus colecciones…'
                          : loaded
                              ? 'No se pudo actualizar la lista; puede no '
                                  'estar al día.'
                              : 'No se pudieron cargar tus colecciones.',
                      style: textTheme.bodySmall,
                    ),
                  ),
                  if (!reading)
                    TextButton(
                      onPressed: _controller.refresh,
                      child: const Text('Reintentar'),
                    ),
                ],
              ),
            ),
          if (loaded && snapshot.collections.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: GraphiteSpacing.s),
              child: Text('Aún no tienes colecciones.',
                  style:
                      textTheme.bodyMedium?.copyWith(color: g.textSecondary)),
            ),
          for (final collection in snapshot.collections)
            CheckboxListTile(
              key: ValueKey('collection-option-${collection.id}'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(collection.name),
              subtitle: Text(
                collection.buildIds.length == 1
                    ? '1 modelo'
                    : '${collection.buildIds.length} modelos',
                style: textTheme.bodySmall,
              ),
              value: members.contains(collection.id),
              onChanged: !saved ||
                      _removing ||
                      !_sameSession ||
                      _controller.isBusy('${collection.id}/${widget.buildId}')
                  ? null
                  : (value) => _toggle(collection, value ?? false),
            ),
          if (_selectorError != null)
            Padding(
              padding: const EdgeInsets.only(top: GraphiteSpacing.s),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline,
                      size: 18, color: Theme.of(context).colorScheme.error),
                  const SizedBox(width: GraphiteSpacing.s),
                  Expanded(
                    child: Text(
                      _selectorError!,
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: GraphiteSpacing.m),
          OutlinedButton.icon(
            onPressed: !saved || !loaded || _removing
                ? null
                : () => setState(() {
                      _step = _Step.newCollection;
                      _nameError = null;
                    }),
            icon: const Icon(Icons.add),
            label: const Text('Nueva colección'),
          ),
          const SizedBox(height: GraphiteSpacing.s),
          TextButton.icon(
            onPressed: !saved || _removing ? null : _requestUnsave,
            icon: _removing
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.bookmark_remove_outlined),
            label: const Text('Quitar de Guardados'),
          ),
        ],
      ),
    );
  }

  Widget _buildNewCollection(BuildContext context) {
    return GraphiteDialogFrame(
      key: const ValueKey('new-collection'),
      title: 'Nueva colección',
      description: 'El modelo se agregará a la nueva colección.',
      leading: IconButton(
        tooltip: 'Volver',
        icon: const Icon(Icons.arrow_back),
        onPressed: _creating ? null : _leaveNewCollection,
      ),
      actions: [
        TextButton(
          onPressed: _creating ? null : _leaveNewCollection,
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _creating ? null : _create,
          child: _creating
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Crear'),
        ),
      ],
      child: TextField(
        controller: _nameController,
        autofocus: true,
        enabled: !_creating,
        maxLength: 60,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _create(),
        onChanged: (_) {
          if (_nameError != null) setState(() => _nameError = null);
        },
        decoration: InputDecoration(
          labelText: 'Nombre',
          errorText: _nameError,
        ),
      ),
    );
  }

  Widget _buildConfirmUnsave(BuildContext context) {
    final count = _controller.snapshot.collectionsOf(widget.buildId).length;
    return GraphiteDialogFrame(
      key: const ValueKey('confirm-unsave'),
      title: 'Quitar de Guardados',
      description: count == 1
          ? 'También se quitará de 1 colección.'
          : 'También se quitará de $count colecciones.',
      actions: [
        TextButton(
          onPressed:
              _removing ? null : () => setState(() => _step = _Step.selector),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _removing ? null : _unsave,
          child: const Text('Quitar'),
        ),
      ],
      child: const SizedBox.shrink(),
    );
  }
}
