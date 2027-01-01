import 'package:flutter/material.dart';

import 'screens/home_shell.dart';
import 'screens/spoof_client_setup_screen.dart';
import 'services/app_state.dart';

class AthenaApp extends StatelessWidget {
  final AppState appState;

  const AthenaApp({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    // Only rebuild MaterialApp when theme, auth, or initialization changes —
    // never on markPostRead/scroll/feed updates!
    return ValueListenableBuilder<int>(
      valueListenable: appState.shellRevision,
      builder: (context, _, _) {
        final palette = appState.palette;
        return MaterialApp(
          title: 'Athena',
          debugShowCheckedModeBanner: false,
          theme: palette.toThemeData(
            voteArrowsUseAccent: appState.voteArrowsUseAccent,
          ),
          home: !appState.initialized
              ? Scaffold(
                  backgroundColor: palette.background,
                  body: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: Image.asset(
                            'assets/icon/athena_icon.png',
                            width: 92,
                            height: 92,
                          ),
                        ),
                        const SizedBox(height: 18),
                        const CircularProgressIndicator(),
                      ],
                    ),
                  ),
                )
              : appState.requiresSpoofClientOnboarding
                  ? SpoofClientSetupScreen(appState: appState)
                  : HomeShell(appState: appState),
        );
      },
    );
  }
}
