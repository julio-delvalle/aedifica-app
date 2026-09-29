/// Client-side configuration. Every value here is injected at build time via
/// --dart-define, so none of these values are written into this
/// repository's source files. That said, --dart-define values are still
/// compiled into the resulting binary as plain compile-time constants —
/// they are not encrypted or hidden from anyone who inspects the built app,
/// so this is not a secret store, only a way to keep values out of version
/// control. Nothing here is ever logged or included in exception messages.
class AppConfig {
  static const String supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String supabasePublishableKey =
      String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  static const String roboflowApiKey =
      String.fromEnvironment('ROBOFLOW_API_KEY');

  static const String catalogBucket = 'catalog';
  static const String defaultPartImagePath = 'parts/default.png';

  /// True once the values required to talk to Supabase were provided.
  static bool get isSupabaseConfigured =>
      supabaseUrl.isNotEmpty && supabasePublishableKey.isNotEmpty;

  /// Throws a [StateError] (never containing the key values themselves) if
  /// Supabase was not configured via --dart-define.
  static void assertSupabaseConfigured() {
    if (!isSupabaseConfigured) {
      throw StateError(
        'Missing Supabase configuration: provide SUPABASE_URL and '
        'SUPABASE_PUBLISHABLE_KEY via --dart-define. '
        'See config/flutter_env.example.json for the expected keys.',
      );
    }
  }

  /// Builds a public URL for [path] inside the `catalog` Storage bucket.
  ///
  /// Accepts paths with or without a leading slash, keeps an already
  /// absolute http(s) URL unchanged, and falls back to
  /// [defaultPartImagePath] when [path] is null, blank, or otherwise
  /// unusable.
  static String catalogAssetUrl(String? path) {
    final normalized = _normalizeCatalogPath(path);
    if (_isAbsoluteUrl(normalized)) {
      return normalized;
    }
    return '$supabaseUrl/storage/v1/object/public/$catalogBucket/$normalized';
  }

  static bool _isAbsoluteUrl(String value) =>
      value.startsWith('http://') || value.startsWith('https://');

  static String _normalizeCatalogPath(String? path) {
    if (path == null) return defaultPartImagePath;
    final trimmed = path.trim();
    if (trimmed.isEmpty) return defaultPartImagePath;
    if (_isAbsoluteUrl(trimmed)) return trimmed;
    return trimmed.startsWith('/') ? trimmed.substring(1) : trimmed;
  }
}
