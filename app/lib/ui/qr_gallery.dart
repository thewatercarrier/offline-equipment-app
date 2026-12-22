/// Demo QR codes. Open them on one device's screen and scan them with the
/// other device's camera. One code has deliberately wrong check digits.
library;

import 'package:equipment_sync/equipment_sync.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../main.dart';
import 'home_screen.dart';
import 'theme.dart';

class QrGallery extends StatelessWidget {
  const QrGallery({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context).setup!;
    final codes = <(String, String, bool)>[
      for (final e in s.equipment) (qrText(e.id), e.name, true),
    ];
    if (s.equipment.isNotEmpty) {
      // A code with deliberately broken check digits (expect INVALID_QR).
      final e = s.equipment.first.id;
      final wrong = ((int.parse(checkDigits(e)) + 73) % 100).toString().padLeft(2, '0');
      codes.add(('EQP-$e-$wrong', 'Wrong check digits', false));
    }
    return Scaffold(
      appBar: AppBar(title: const Text('QR codes')),
      body: Column(children: [
        // The status bar is visible on every screen (network, battery, pending).
        const StatusBar(),
        Expanded(child: GridView.extent(
        padding: const EdgeInsets.all(16),
        maxCrossAxisExtent: 260,
        mainAxisSpacing: 14,
        crossAxisSpacing: 14,
        childAspectRatio: 0.78,
        children: [
          for (final (text, name, valid) in codes)
            Card(
              color: Colors.white,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(children: [
                  Expanded(child: QrImageView(data: text, backgroundColor: Colors.white)),
                  const SizedBox(height: 8),
                  Text(text,
                      style: const TextStyle(
                          color: Colors.black, fontWeight: FontWeight.w700, fontFamily: 'Menlo')),
                  const SizedBox(height: 2),
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: valid ? Colors.black54 : Palette.rejected)),
                ]),
              ),
            ),
        ],
      )),
      ]),
    );
  }
}
