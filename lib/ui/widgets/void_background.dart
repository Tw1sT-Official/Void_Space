import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import '../../engine/void_state.dart';

class VoidBackground extends StatelessWidget {
  final VoidState state;
  final Widget child;

  const VoidBackground({super.key, required this.state, required this.child});

  @override
  Widget build(BuildContext context) {
    Widget bg;
    switch (state.bgMode) {
      case BackgroundMode.twistDark:
        bg = Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFF07070B),
                const Color(0xFF0D0910),
                state.accentColor.withOpacity(0.10),
              ],
            ),
          ),
        );
        break;
      case BackgroundMode.solidColor:
        bg = Container(color: state.solidBgColor);
        break;
      case BackgroundMode.gradient:
        bg = Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [state.gradientStart, state.gradientEnd],
            ),
          ),
        );
        break;
      case BackgroundMode.image:
        final path = state.customBgImagePath;
        if (path != null && File(path).existsSync()) {
          bg = Stack(
            fit: StackFit.expand,
            children: [
              Image.file(File(path), fit: BoxFit.cover),
              if (state.bgBlur > 0.2)
                BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: state.bgBlur, sigmaY: state.bgBlur),
                  child: const SizedBox.expand(),
                ),
              Container(color: Colors.black.withOpacity(state.bgDim.clamp(0.1, 0.94))),
            ],
          );
        } else {
          bg = Container(color: const Color(0xFF08080C));
        }
        break;
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        bg,
        child,
      ],
    );
  }
}
