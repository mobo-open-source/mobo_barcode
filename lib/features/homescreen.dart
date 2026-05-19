import 'package:flutter/material.dart';

/// Placeholder home screen shown while the main navigation scaffold is loading.
class Homescreen extends StatelessWidget {
  const Homescreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Text("Home screeen"),
      ),
    );
  }
}
