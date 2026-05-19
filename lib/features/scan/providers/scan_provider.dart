import 'package:flutter/material.dart';
import '../model/scan_model.dart';

/// Provides the list of scan tips shown on the scanner page.
class ScanProvider extends ChangeNotifier {
  final List<ScanTip> _tips = [
    ScanTip(
      icon: Icons.inventory_2_outlined,
      text: 'Scan A Product Or Its Packaging To Locate It',
      emphasize: 'Product',
    ),
    ScanTip(
      icon: Icons.local_shipping_outlined,
      text: 'Scan A Tracking Number To Find A Transfer',
      emphasize: 'Tracking Number',
    ),
    ScanTip(
      icon: Icons.settings_outlined,
      text: 'Scan An Operation Type To Start It',
      emphasize: 'Operation Type',
    ),
    ScanTip(
      icon: Icons.assignment_outlined,
      text: 'Scan A Picking To Open It',
      emphasize: 'Picking',
    ),
  ];

  List<ScanTip> get tips => _tips;
}
