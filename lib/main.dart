import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'data/app_db.dart';
import 'data/chat_repository.dart';
import 'llm/llm_service.dart';
import 'perf/perf_service.dart';
import 'screens/chat_list.dart';
import 'screens/chat_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/image_viewer.dart';
import 'model/settings_provider.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  // Lock to portrait
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  
  // Initialize database
  final database = AppDatabase();
  final chatRepository = ChatRepository(database);
  final llmService = LlmService();
  final perfService = PerfService();
  final settingsProvider = SettingsProvider();
  
  await settingsProvider.load();
  
  runApp(
    MultiProvider(
      providers: [
        Provider<AppDatabase>.value(value: database),
        Provider<ChatRepository>.value(value: chatRepository),
        Provider<LlmService>.value(value: llmService),
        Provider<PerfService>.value(value: perfService),
        ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
      ],
      child: const DarkIdolApp(),
    ),
  );
}

class DarkIdolApp extends StatelessWidget {
  const DarkIdolApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DarkIdol Offline Chat',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.dark(
          primary: Colors.deepPurple.shade300,
          secondary: Colors.purpleAccent.shade100,
          surface: const Color(0xFF1E1E2E),
          background: const Color(0xFF11111B),
        ),
        scaffoldBackgroundColor: const Color(0xFF11111B),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF1E1E2E),
          elevation: 0,
        ),
        cardTheme: const CardThemeData(
          color: Color(0xFF1E1E2E),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFF313244),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      initialRoute: '/',
      onGenerateRoute: (settings) {
        switch (settings.name) {
          case '/':
            return MaterialPageRoute(
              builder: (_) => const ChatListScreen(),
            );
          case '/chat':
            final args = settings.arguments as Map<String, dynamic>?;
            return MaterialPageRoute(
              builder: (_) => ChatScreen(
                conversationId: args?['conversationId'] as int?,
              ),
            );
          case '/settings':
            return MaterialPageRoute(
              builder: (_) => const SettingsScreen(),
            );
          case '/image_viewer':
            final args = settings.arguments as Map<String, dynamic>;
            return MaterialPageRoute(
              builder: (_) => ImageViewerScreen(
                imagePath: args['imagePath'] as String,
                heroTag: args['heroTag'] as String?,
              ),
            );
          default:
            return MaterialPageRoute(
              builder: (_) => const ChatListScreen(),
            );
        }
      },
    );
  }
}
