import 'package:invontaire_local/data/model/user_model.dart';

/// Difference between the employee context known by the app and the one on
/// the server (emplacement / round can be changed by an administrator while
/// the employee is logged in).
class EmployeeContextChange {
  final User before;
  final User after;

  const EmployeeContextChange._(this.before, this.after);

  factory EmployeeContextChange.between(User before, User after) => EmployeeContextChange._(before, after);

  bool get emplacementChanged => before.usrLemp != after.usrLemp;
  bool get roundChanged => before.usrPntg != after.usrPntg;
  bool get hasChanged => emplacementChanged || roundChanged;

  String _name(String? nom, int? no) => (nom ?? '').isNotEmpty ? nom! : (no == null ? 'aucun' : 'n°$no');

  /// French message shown to the employee.
  String describe() {
    final lines = <String>[];
    if (emplacementChanged) {
      lines.add('Emplacement : ${_name(before.usrLempNom, before.usrLemp)} → ${_name(after.usrLempNom, after.usrLemp)}');
    }
    if (roundChanged) {
      lines.add('Tournée : ${_name(before.usrPntgNom, before.usrPntg)} → ${_name(after.usrPntgNom, after.usrPntg)}');
    }
    lines.add(
      'Les nouvelles saisies seront enregistrées dans la nouvelle affectation. '
      'Les saisies déjà faites restent rattachées à leur tournée d\'origine.',
    );
    return lines.join('\n');
  }

  /// Null when the employee can record inventory; otherwise the reason.
  static String? missingContext(User? user) {
    if (user == null || user.usrNo == null) return 'Utilisateur inconnu : reconnectez-vous.';
    if (user.usrLemp == null) return "Aucun emplacement n'est affecté à votre compte. Contactez l'administrateur.";
    if (user.usrPntg == null) return "Aucune tournée (pointage) n'est affectée à votre compte. Contactez l'administrateur.";
    return null;
  }
}
