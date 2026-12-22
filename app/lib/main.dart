import 'package:material_ui/material_ui.dart';

import 'services/app_state.dart';
import 'ui/home_screen.dart';
import 'ui/setup_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = await AppState.start();
  runApp(LabEquipmentApp(state: state));
}

/// Puts the state object into the widget tree; dependent widgets rebuild
/// when it changes.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
      : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Access without subscribing to rebuilds (for button handlers).
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

class LabEquipmentApp extends StatelessWidget {
  final AppState state;
  const LabEquipmentApp({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: MaterialApp(
        title: 'Lab Equipment',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        home: Builder(
          builder: (context) => AppScope.of(context).isSetUp
              ? const HomeScreen()
              : const SetupScreen(),
        ),
      ),
    );
  }
}
