import 'package:invontaire_local/class/crud.dart';

/// Simple French (title, message) for a failed API call. Technical details
/// (HTTP codes, exceptions) stay in the logs.
(String, String) describeApiProblem(ApiResponse r) {
  if (r.failure == ApiFailure.missingApiKey) {
    return (
      'Configuration invalide',
      "Cette version de l'application a été compilée sans clé API. Installez une version correcte (voir README).",
    );
  }
  if (r.isApiKeyRejected) {
    return (
      'Clé API refusée',
      "Le serveur refuse la clé de l'application. Mettez l'application à jour ou contactez l'administrateur.",
    );
  }
  if (r.failure == ApiFailure.timeout) {
    return ('Serveur trop lent', 'Le serveur ne répond pas. Réessayez dans un instant.');
  }
  if (!r.answered) {
    return ('Hors ligne', 'Impossible de joindre le serveur. Vérifiez la connexion Internet.');
  }
  if (r.statusCode >= 500) {
    return ('Serveur indisponible', 'Le serveur rencontre un problème. Réessayez plus tard.');
  }
  return ('Erreur', 'Le serveur a refusé la demande (code ${r.statusCode}).');
}
