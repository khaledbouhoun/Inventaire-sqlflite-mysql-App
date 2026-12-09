import 'package:invontaire_local/constant/app_config.dart';

class AppLink {
  // ===============================
  // Base server URL
  // ===============================
  // Default: https://inventaire.zakawatt.com/api — override with API_BASE_URL in env.json.
  static const String server = AppConfig.apiBaseUrl;
  //
  // ===============================
  // Test Endpoint
  // ===============================
  static const String test = "$server/test";

  // ===============================
  // User Endpoints
  // ===============================
  static const String users = "$server/user"; // GET all users, POST register
  static const String login = "$server/user/login";
  static const String logout = "$server/user/logout";
  static const String userDirectory = "$server/user/directory"; // names only (login screen)
  static const String me = "$server/user/me"; // the logged-in employee

  // ===============================
  // Client settings (client_mode: qr | barcode), servers from Dec 2026
  // ===============================
  static const String settings = "$server/settings";

  // ===============================
  // Product Endpoints
  // ===============================
  static const String products = "$server/products"; // GET list or POST create
  static const String importProducts = "$server/products/import"; // POST import Excel

  // ===============================
  // Lemplacement Endpoints
  // ===============================
  static const String lemplacements = "$server/lemplacements"; // GET all, POST create

  // ===============================
  // Gestqr Endpoints
  // ===============================
  static const String gestqr = "$server/gestqr"; // GET all, POST create
  // One QR generation (product prd_qr + QR record) in one request (servers from Dec 2026).
  static const String gestqrGenerate = "$server/gestqr/generate";
  // Products with a QR record at an emplacement, any employee (servers from Dec 2026).
  static const String gestqrGenerated = "$server/gestqr/generated";

  // ===============================
  // Invontaie Endpoints
  // ===============================
  static const String invontaies = "$server/invontaies"; // GET all, POST create
}
