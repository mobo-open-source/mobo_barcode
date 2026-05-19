import 'package:flutter/material.dart';

/// A single tip entry displayed on the scan page to guide the user on what to scan.
class ScanTip {
  final IconData icon;
  final String text;
  final String emphasize;

  ScanTip({required this.icon, required this.text, required this.emphasize});
}
