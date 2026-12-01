import 'package:flutter/material.dart';
import 'package:kkiapay_flutter_sdk/kkiapay_flutter_sdk.dart';

import '../api/dto.dart' show WidgetSession;
import 'device.dart';

/// En test, le widget ne s'ouvre pas : il « rend » cet identifiant de transaction (nul : fermé sans payer).
String? kkiapayTestTransaction = 'tx-test';

/// Ouvre le widget KKiaPay pour la session donnée par le serveur et rend l'identifiant de transaction
/// (nul si le chargeur ferme sans payer). Le résultat du widget ne prouve rien : seul le serveur dit
/// si le paiement a réussi (`payment:status`, `GET /payments/:id`).
Future<String?> openKkiapay(BuildContext context, WidgetSession session, {required String reason}) async {
  if (inTest) return kkiapayTestTransaction;
  return Navigator.of(context).push<String?>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => _KkiapayPage(session: session, reason: reason)),
  );
}

class _KkiapayPage extends StatefulWidget {
  const _KkiapayPage({required this.session, required this.reason});
  final WidgetSession session;
  final String reason;

  @override
  State<_KkiapayPage> createState() => _KkiapayPageState();
}

class _KkiapayPageState extends State<_KkiapayPage> {
  bool _closed = false;

  /// Le widget ne se ferme pas seul : on revient à l'app au succès, à l'échec ou à la fermeture.
  void _onResult(Map<String, dynamic> result, BuildContext _) {
    if (_closed || result['status'] == CallbackStatus.PAYMENT_INIT.name) return;
    _closed = true;
    if (mounted) Navigator.of(context).pop(result['transactionId'] as String?);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Paiement sécurisé'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: 'Fermer',
          onPressed: () {
            _closed = true;
            Navigator.of(context).pop();
          },
        ),
      ),
      body: KKiaPay(
        amount: s.amount,
        apikey: s.publicKey,
        sandbox: s.sandbox,
        // Le widget attend les chiffres seuls : 2290197000012.
        phone: s.phone.replaceAll(RegExp(r'\D'), ''),
        partnerId: s.reference,
        data: s.reference,
        reason: widget.reason,
        callback: _onResult,
      ),
    );
  }
}
