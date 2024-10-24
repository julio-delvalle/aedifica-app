class AppConfig {
  static const String ASSETS_URL = "https://bindieohyrpveakszzkn.supabase.co/storage/v1/object/public/Aedifica%20assets";
  
  // You can add other global constants here
  static String getFullImageUrl(String path) {
    return ASSETS_URL + path;
  }
}