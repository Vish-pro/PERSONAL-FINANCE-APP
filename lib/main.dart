import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'auth/google_auth.dart';
import 'config.dart';
import 'data/db.dart';
import 'ui/app_data.dart';
import 'ui/home.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('en_IN');
  final data = AppData(AppDb(), GoogleAuth());
  runApp(FinanceApp(data: data));
}

class FinanceApp extends StatelessWidget {
  const FinanceApp({super.key, required this.data});
  final AppData data;

  @override
  Widget build(BuildContext context) => AppScope(
        data: data,
        child: MaterialApp(
          title: AppConfig.appName,
          debugShowCheckedModeBanner: false,
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          locale: const Locale('en', 'IN'),
          supportedLocales: const [Locale('en', 'IN'), Locale('en', 'US')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const HomeShell(),
        ),
      );
}
