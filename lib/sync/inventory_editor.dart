import 'package:invontaire_local/data/db_helper.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/sync/employee_context.dart';
import 'package:invontaire_local/sync/sync_models.dart';

/// Saves a count for [prdNo] in the employee's CURRENT context and returns
/// the stored line.
///
/// The line is matched on the full business identity (product + round +
/// user + emplacement), so a line of another round is never reused and
/// quantities are never moved to a new round. Editing an existing line keeps
/// its client id and the server revision it is based on, and bumps its local
/// edit counter.
Future<Invontaie> saveInventoryCount({
  required DBHelper db,
  required User user,
  required String prdNo,
  String? prdNom,
  required String exp,
  required double qte,
  DateTime? now,
}) async {
  final missing = EmployeeContextChange.missingContext(user);
  if (missing != null) throw StateError(missing);

  final existing = await db.findInventoryLine(usrNo: user.usrNo!, lempNo: user.usrLemp!, pntgNo: user.usrPntg!, prdNo: prdNo);

  final Invontaie line;
  if (existing == null) {
    line = Invontaie(
      invLempNo: user.usrLemp,
      invLempNom: user.usrLempNom,
      invPntgNo: user.usrPntg,
      invPntgNom: user.usrPntgNom,
      invUsrNo: user.usrNo,
      invUsrNom: user.usrNom,
      invPrdNo: prdNo,
      invPrdNom: prdNom,
      invExp: exp,
      invQte: qte,
      invDate: now ?? DateTime.now(),
      isUploaded: SyncState.pending,
      invUuid: newUuid(),
      invClientRev: 1,
    );
  } else {
    final inConflict = existing.isUploaded == SyncState.failed && existing.syncErrorCode == SyncErrorCode.conflict;
    line = existing
      ..invExp = exp
      ..invQte = qte
      ..invUuid = (existing.invUuid ?? '').isEmpty ? newUuid() : existing.invUuid
      ..invClientRev = existing.invClientRev + 1
      // A conflict stays visible until the employee resolves it explicitly.
      ..isUploaded = inConflict ? SyncState.failed : SyncState.pending
      ..syncError = inConflict ? existing.syncError : null
      ..syncErrorCode = inConflict ? existing.syncErrorCode : null;
  }

  final id = await db.insertOrUpdateInvontaie(line);
  if (id == null) throw StateError("Échec de l'enregistrement local");
  return (await db.getInvontaieById(id))!;
}
