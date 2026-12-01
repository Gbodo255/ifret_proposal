// Compte à rebours des offres et du QR du solde : il suit une nouvelle échéance.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ifret/screens/transporteur/labels.dart';
import 'package:ifret/theme/tokens.dart';

void main() {
  testWidgets('QR renouvelé : le compte à rebours repart sur la nouvelle échéance', (tester) async {
    var renewals = 0;
    late StateSetter setUntil;
    var until = DateTime.now().add(const Duration(seconds: 2));
    await tester.pumpWidget(MaterialApp(
      theme: ifretTheme(),
      home: Scaffold(
        body: StatefulBuilder(builder: (context, setState) {
          setUntil = setState;
          return Countdown(until, prefix: 'Valable encore', onDone: () => renewals++);
        }),
      ),
    ));
    expect(find.textContaining('Valable encore 0:0'), findsOneWidget);

    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2100)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Expirée'), findsOneWidget);
    expect(renewals, 1);

    // Le serveur rend un nouveau QR, valable 5 minutes.
    setUntil(() => until = DateTime.now().add(const Duration(minutes: 5)));
    await tester.pump();
    expect(find.text('Valable encore 4:59'), findsOneWidget);
    // Une seconde passe : le minuteur, relancé, rafraîchit l'affichage.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1100)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Valable encore 4:59'), findsNothing);
    expect(find.textContaining('Valable encore 4:5'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
