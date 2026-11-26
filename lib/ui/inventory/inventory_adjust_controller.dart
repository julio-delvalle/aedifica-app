import 'dart:async';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:flutter/foundation.dart';

enum PartSearchStatus { idle, loading, ready, error }

enum AdjustDirection { add, remove }

/// Why the typed change can't be sent yet.
enum AdjustInputIssue { missingAmount, invalidAmount, exceedsHeld }

/// What the server confirmed after a successful adjustment.
class InventoryAdjustmentResult {
  final CatalogPart part;
  final int quantityChange;
  final int? newQuantity;

  const InventoryAdjustmentResult({
    required this.part,
    required this.quantityChange,
    required this.newQuantity,
  });
}

/// State for the manual adjustment screen: part search, the chosen part, the
/// typed delta and the single in-flight call to public.adjust_inventory.
///
/// A write is only ever sent from [submit], never repeated on its own; when
/// its outcome is uncertain the user is told so and decides what to do next.
class InventoryAdjustController extends ChangeNotifier {
  InventoryAdjustController({
    required InventoryRepository repository,
    required AuthUserSource authUserSource,
    CatalogPart? initialPart,
    Map<String, int>? currentQuantities,
  })  : _repository = repository,
        _authUserSource = authUserSource,
        _selectedPart = initialPart,
        _currentQuantities = currentQuantities;

  final InventoryRepository _repository;
  final AuthUserSource _authUserSource;

  /// Balances from the last successful inventory load, or null if unknown.
  /// Parts missing from a known map are held 0 times.
  Map<String, int>? _currentQuantities;

  StreamSubscription<String?>? _authSubscription;
  String? _userId;
  bool _disposed = false;

  // The whole catalog, read once and filtered locally by [_query].
  int _catalogLoadId = 0;
  String _query = '';
  PartSearchStatus _searchStatus = PartSearchStatus.idle;
  List<CatalogPart> _catalog = const [];

  CatalogPart? _selectedPart;
  AdjustDirection _direction = AdjustDirection.add;
  String _amountText = '';

  bool _isSubmitting = false;
  InventoryAdjustmentFailure? _submitFailure;
  bool _lastAttemptUncertain = false;

  bool get isSignedIn => _userId != null;
  String get query => _query;
  PartSearchStatus get searchStatus => _searchStatus;

  /// Catalog parts matching [query] by number or name (every part when
  /// the query is blank); empty until the catalog is loaded.
  List<CatalogPart> get results => _searchStatus == PartSearchStatus.ready
      ? filterCatalogParts(_catalog, _query)
      : const [];

  /// Whether the catalog read had no parts at all.
  bool get catalogIsEmpty =>
      _searchStatus == PartSearchStatus.ready && _catalog.isEmpty;

  /// Whether the catalog read hit [InventoryRepository.catalogLimit].
  bool get catalogTruncated =>
      _catalog.length >= InventoryRepository.catalogLimit;
  CatalogPart? get selectedPart => _selectedPart;
  AdjustDirection get direction => _direction;
  String get amountText => _amountText;
  bool get isSubmitting => _isSubmitting;

  /// Why the last submit failed, until the user changes something.
  InventoryAdjustmentFailure? get submitFailure => _submitFailure;

  /// True after a submit whose outcome could not be confirmed.
  bool get lastAttemptUncertain => _lastAttemptUncertain;

  void start() {
    _authSubscription ??= _authUserSource.userIdChanges.listen(_onUserChanged);
    _userId = _authUserSource.currentUserId;
    _notify();
    if (_userId != null) _loadCatalog();
  }

  // Search -----------------------------------------------------------------

  void updateQuery(String query) {
    _query = query;
    _notify();
  }

  Future<void> retrySearch() => _loadCatalog();

  Future<void> _loadCatalog() async {
    final loadId = ++_catalogLoadId;
    _searchStatus = PartSearchStatus.loading;
    _notify();
    try {
      final parts = await _repository.listCatalogParts();
      if (_disposed || loadId != _catalogLoadId) return;
      _catalog = List.unmodifiable(parts);
      _searchStatus = PartSearchStatus.ready;
    } catch (_) {
      if (_disposed || loadId != _catalogLoadId) return;
      _catalog = const [];
      _searchStatus = PartSearchStatus.error;
    }
    _notify();
  }

  // Selection and delta ----------------------------------------------------

  void selectPart(CatalogPart part) {
    if (_isSubmitting) return;
    _selectedPart = part;
    _clearFailure();
    _notify();
  }

  void clearSelection() {
    if (_isSubmitting) return;
    _selectedPart = null;
    _clearFailure();
    _notify();
  }

  void setDirection(AdjustDirection direction) {
    if (_isSubmitting) return;
    _direction = direction;
    _clearFailure();
    _notify();
  }

  void setAmountText(String text) {
    if (_isSubmitting) return;
    _amountText = text;
    _clearFailure();
    _notify();
  }

  /// How many units the user holds of [partNumber], or null if unknown.
  int? heldQuantityOf(String partNumber) {
    final known = _currentQuantities;
    if (known == null) return null;
    return known[partNumber] ?? 0;
  }

  int? get _amount {
    final value = int.tryParse(_amountText.trim());
    if (value == null ||
        value <= 0 ||
        value > InventoryRepository.maxQuantityChange) {
      return null;
    }
    return value;
  }

  /// The signed delta to send: positive adds, negative removes.
  int? get quantityChange {
    final amount = _amount;
    if (amount == null) return null;
    return _direction == AdjustDirection.add ? amount : -amount;
  }

  AdjustInputIssue? get inputIssue {
    if (_amountText.trim().isEmpty) return AdjustInputIssue.missingAmount;
    final change = quantityChange;
    if (change == null) return AdjustInputIssue.invalidAmount;
    final held = heldQuantityOfSelected;
    if (change < 0 && held != null && held + change < 0) {
      return AdjustInputIssue.exceedsHeld;
    }
    return null;
  }

  int? get heldQuantityOfSelected {
    final part = _selectedPart;
    return part == null ? null : heldQuantityOf(part.partNumber);
  }

  /// Balance after the change, when the current balance is known.
  int? get projectedQuantity {
    final held = heldQuantityOfSelected;
    final change = quantityChange;
    if (held == null || change == null) return null;
    return held + change;
  }

  bool get canSubmit =>
      isSignedIn &&
      _selectedPart != null &&
      inputIssue == null &&
      !_isSubmitting;

  // Submission -------------------------------------------------------------

  /// Sends the change once. Returns the server-confirmed result, or null if
  /// nothing was confirmed (see [submitFailure]). Calls made while a request
  /// is in flight are ignored.
  Future<InventoryAdjustmentResult?> submit() async {
    if (_isSubmitting) return null;
    final userId = _userId;
    final part = _selectedPart;
    final change = quantityChange;
    if (userId == null) {
      _submitFailure = InventoryAdjustmentFailure.signedOut;
      _notify();
      return null;
    }
    if (part == null || change == null || inputIssue != null) return null;

    _isSubmitting = true;
    _submitFailure = null;
    _notify();

    try {
      final newQuantity =
          await _repository.adjustInventory(part.partNumber, change);
      _isSubmitting = false;
      _lastAttemptUncertain = false;
      _notify();
      // A result for an account that is no longer signed in is not shown.
      if (userId != _userId) return null;
      return InventoryAdjustmentResult(
        part: part,
        quantityChange: change,
        newQuantity: newQuantity,
      );
    } on InventoryAdjustmentException catch (error) {
      _isSubmitting = false;
      if (userId == _userId) {
        _submitFailure = error.failure;
        if (error.outcomeUncertain) _lastAttemptUncertain = true;
      }
      _notify();
      return null;
    }
  }

  void _clearFailure() {
    // The "may have been applied" warning outlives edits until a later
    // submit is confirmed, so it can't be missed before sending again.
    _submitFailure = null;
  }

  void _onUserChanged(String? userId) {
    if (userId == _userId) return;
    _userId = userId;
    // Everything here described the previous account.
    _currentQuantities = null;
    _query = '';
    _selectedPart = null;
    _amountText = '';
    _submitFailure = null;
    _lastAttemptUncertain = false;
    _notify();
    // The catalog is the same for every account; read it if still missing.
    if (userId != null && _searchStatus != PartSearchStatus.ready) {
      _loadCatalog();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _authSubscription?.cancel();
    super.dispose();
  }
}
