import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:url_launcher/url_launcher.dart';

const String workerUrl =
    'https://aria-ai-engine.arialivechat.workers.dev';

const FlutterSecureStorage secureStorage = FlutterSecureStorage();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AriaAI());
}

// --------------------------------------------------
// MODELS
// --------------------------------------------------

class ChatMessage {
  final String text;
  final bool isUser;
  final DateTime time;

  ChatMessage({
    required this.text,
    required this.isUser,
    DateTime? time,
  }) : time = time ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'text': text,
        'isUser': isUser,
        'time': time.toIso8601String(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    return ChatMessage(
      text: json['text']?.toString() ?? '',
      isUser: json['isUser'] == true,
      time: DateTime.tryParse(
            json['time']?.toString() ?? '',
          ) ??
          DateTime.now(),
    );
  }
}

class ChatConversation {
  String id;
  String title;
  List<ChatMessage> messages;
  bool pinned;

  ChatConversation({
    required this.id,
    required this.title,
    required this.messages,
    this.pinned = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'messages': messages.map((m) => m.toJson()).toList(),
        'pinned': pinned,
      };

  factory ChatConversation.fromJson(Map<String, dynamic> json) {
    return ChatConversation(
      id: json['id']?.toString() ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      title: json['title']?.toString() ?? 'گفتگوی جدید',
      messages: (json['messages'] as List? ?? [])
          .whereType<Map>()
          .map(
            (m) => ChatMessage.fromJson(
              Map<String, dynamic>.from(m),
            ),
          )
          .toList(),
      pinned: json['pinned'] == true,
    );
  }
}

// --------------------------------------------------
// APP
// --------------------------------------------------

class AriaAI extends StatefulWidget {
  const AriaAI({super.key});

  @override
  State<AriaAI> createState() => _AriaAIState();
}

class _AriaAIState extends State<AriaAI> {
  ThemeMode themeMode = ThemeMode.dark;
  Color accent = const Color(0xFF2878E7);

  @override
  void initState() {
    super.initState();
    loadAppearance();
  }

  Future<void> loadAppearance() async {
    final prefs = await SharedPreferences.getInstance();

    final mode = prefs.getString('themeMode') ?? 'dark';
    final color = prefs.getInt('accentColor') ?? 0xFF2878E7;

    if (!mounted) return;

    setState(() {
      themeMode = mode == 'light'
          ? ThemeMode.light
          : mode == 'system'
              ? ThemeMode.system
              : ThemeMode.dark;
      accent = Color(color);
    });
  }

  Future<void> saveAppearance() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('themeMode', themeMode.name);
    await prefs.setInt('accentColor', accent.toARGB32());
  }

  void changeTheme(ThemeMode mode) {
    setState(() => themeMode = mode);
    saveAppearance();
  }

  void changeColor(Color color) {
    setState(() => accent = color);
    saveAppearance();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ARIA AI',
      themeMode: themeMode,
      theme: ThemeData(
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: AriaHome(
        accent: accent,
        onColorChanged: changeColor,
        onThemeChanged: changeTheme,
      ),
    );
  }
}

// --------------------------------------------------
// HOME
// --------------------------------------------------

class AriaHome extends StatefulWidget {
  final Color accent;
  final ValueChanged<Color> onColorChanged;
  final ValueChanged<ThemeMode> onThemeChanged;

  const AriaHome({
    super.key,
    required this.accent,
    required this.onColorChanged,
    required this.onThemeChanged,
  });

  @override
  State<AriaHome> createState() => _AriaHomeState();
}

class _AriaHomeState extends State<AriaHome> {
  final TextEditingController controller = TextEditingController();
  final ScrollController scrollController = ScrollController();
  final stt.SpeechToText speech = stt.SpeechToText();

  List<ChatConversation> conversations = [];
  ChatConversation? current;

  bool loading = false;
  bool initializing = true;
  bool eduMode = false;
  bool loggedIn = false;

  bool speechInitialized = false;
  bool speechAvailable = false;
  bool isListening = false;

  String speechBaseText = '';
  String username = '';
  String token = '';

  String get conversationStorageKey {
    if (loggedIn && username.isNotEmpty) {
      return 'aria_conversations_user_${username.toLowerCase()}';
    }
    return 'aria_conversations_guest';
  }

  @override
  void initState() {
    super.initState();
    loadLocalData();
  }

  // ------------------------------------------------
  // ARIA CHAT WEBSITE
  // ------------------------------------------------

  Future<void> openAriaChat() async {
    Navigator.pop(context);

    final uri = Uri.parse('https://arialivechat.github.io/');

    try {
      final opened = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );

      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('باز کردن سایت ARIA Chat ممکن نشد.'),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('خطا در باز کردن سایت ARIA Chat'),
        ),
      );
    }
  }

  // ------------------------------------------------
  // ACCOUNT SESSION
  // ------------------------------------------------

  Future<void> loadLocalData() async {
    try {
      token = await secureStorage.read(key: 'aria_token') ?? '';

      if (token.isNotEmpty) {
        try {
          final response = await http
              .post(
                Uri.parse('$workerUrl/auth/me'),
                headers: {
                  'Content-Type': 'application/json',
                  'Authorization': 'Bearer $token',
                },
              )
              .timeout(const Duration(seconds: 20));

          final data = jsonDecode(response.body);

          if (response.statusCode == 200 &&
              data is Map &&
              data['success'] == true &&
              data['user'] is Map) {
            username =
                data['user']['username']?.toString() ?? '';
            loggedIn = username.isNotEmpty;
          } else {
            await clearLocalSession();
          }
        } catch (_) {
          // اگر اینترنت موقتاً قطع باشد، نشست ذخیره‌شده را نگه می‌داریم.
          username = '';
          final prefs = await SharedPreferences.getInstance();
          username = prefs.getString('aria_username') ?? '';
          loggedIn = username.isNotEmpty;
        }
      }

      if (!loggedIn) {
        username = '';
      }

      await loadConversations();

      if (conversations.isEmpty) {
        createInitialConversation();
        await saveLocalData();
      } else {
        current = conversations.first;
      }
    } catch (e) {
      conversations = [];
      createInitialConversation();
    }

    if (mounted) {
      setState(() => initializing = false);
    }
  }

  Future<void> clearLocalSession() async {
    await secureStorage.delete(key: 'aria_token');

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('aria_username');

    token = '';
    username = '';
    loggedIn = false;
  }

  Future<void> loadConversations() async {
    final prefs = await SharedPreferences.getInstance();

    final raw = prefs.getString(conversationStorageKey);

    conversations = [];

    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List;

        conversations = list
            .whereType<Map>()
            .map(
              (e) => ChatConversation.fromJson(
                Map<String, dynamic>.from(e),
              ),
            )
            .toList();
      } catch (_) {
        conversations = [];
      }
    }

    conversations.sort((a, b) {
      if (a.pinned == b.pinned) return 0;
      return a.pinned ? -1 : 1;
    });

    current = conversations.isNotEmpty ? conversations.first : null;
  }

  Future<void> saveLocalData() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(
      conversationStorageKey,
      jsonEncode(
        conversations.map((e) => e.toJson()).toList(),
      ),
    );
  }

  Future<void> activateAccount({
    required String newToken,
    required String newUsername,
  }) async {
    await saveLocalData();

    token = newToken;
    username = newUsername;
    loggedIn = true;

    await secureStorage.write(
      key: 'aria_token',
      value: newToken,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('aria_username', newUsername);

    await loadConversations();

    if (conversations.isEmpty) {
      createInitialConversation();
      await saveLocalData();
    }

    if (mounted) {
      setState(() {});
    }
  }

  Future<void> logoutAccount() async {
    final oldToken = token;

    try {
      if (oldToken.isNotEmpty) {
        await http
            .post(
              Uri.parse('$workerUrl/auth/logout'),
              headers: {
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $oldToken',
              },
              body: jsonEncode({}),
            )
            .timeout(const Duration(seconds: 15));
      }
    } catch (_) {
      // حتی در صورت قطع اینترنت، خروج محلی انجام می‌شود.
    }

    await clearLocalSession();
    await loadConversations();

    if (conversations.isEmpty) {
      createInitialConversation();
      await saveLocalData();
    }

    if (mounted) {
      setState(() {});
    }
  }

  // ------------------------------------------------
  // CONVERSATIONS
  // ------------------------------------------------

  String createConversationId() {
    return DateTime.now().microsecondsSinceEpoch.toString();
  }

  void createInitialConversation() {
    final conversation = ChatConversation(
      id: createConversationId(),
      title: 'گفتگوی جدید',
      messages: [],
    );

    conversations = [conversation];
    current = conversation;
  }

  void newConversation() {
    final conversation = ChatConversation(
      id: createConversationId(),
      title: 'گفتگوی جدید',
      messages: [],
    );

    setState(() {
      conversations.insert(0, conversation);
      current = conversation;
    });

    saveLocalData();
  }

  void openConversation(ChatConversation conversation) {
    setState(() => current = conversation);
    Navigator.pop(context);
  }

  Future<void> deleteConversation(
    ChatConversation conversation,
  ) async {
    setState(() {
      conversations.remove(conversation);

      if (current == conversation) {
        current = conversations.isNotEmpty
            ? conversations.first
            : null;
      }
    });

    if (current == null) {
      final replacement = ChatConversation(
        id: createConversationId(),
        title: 'گفتگوی جدید',
        messages: [],
      );

      setState(() {
        conversations.add(replacement);
        current = replacement;
      });
    }

    await saveLocalData();
  }

  Future<void> renameConversation(
    ChatConversation conversation,
  ) async {
    final textController = TextEditingController(
      text: conversation.title,
    );

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تغییر نام گفتگو'),
        content: TextField(
          controller: textController,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'نام گفتگو',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('لغو'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              textController.text.trim(),
            ),
            child: const Text('ذخیره'),
          ),
        ],
      ),
    );

    textController.dispose();

    if (result != null && result.isNotEmpty) {
      setState(() => conversation.title = result);
      await saveLocalData();
    }
  }

  // ------------------------------------------------
  // MICROPHONE
  // ------------------------------------------------

  Future<void> toggleMicrophone() async {
    if (loading) return;

    if (speech.isListening) {
      await speech.stop();

      if (mounted) {
        setState(() => isListening = false);
      }
      return;
    }

    try {
      if (!speechInitialized) {
        speechAvailable = await speech.initialize(
          onStatus: (status) {
            if (!mounted) return;
            setState(() {
              isListening = status == 'listening';
            });
          },
          onError: (error) {
            if (!mounted) return;

            setState(() => isListening = false);

            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('خطای میکروفن: ${error.errorMsg}'),
              ),
            );
          },
        );

        speechInitialized = true;
      }

      if (!speechAvailable) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'تشخیص گفتار در دستگاه در دسترس نیست. '
              'مجوز میکروفن و سرویس تشخیص گفتار را بررسی کن.',
            ),
          ),
        );
        return;
      }

      final locales = await speech.locales();

      final persianLocales = locales.where(
        (locale) => locale.localeId.toLowerCase().startsWith('fa'),
      );

      final String? selectedLocale = persianLocales.isNotEmpty
          ? persianLocales.first.localeId
          : null;

      speechBaseText = controller.text.trim();

      await speech.listen(
        localeId: selectedLocale,
        listenFor: const Duration(minutes: 1),
        pauseFor: const Duration(seconds: 4),
        onResult: (result) {
          if (!mounted) return;

          final recognized = result.recognizedWords.trim();

          final newText = speechBaseText.isEmpty
              ? recognized
              : recognized.isEmpty
                  ? speechBaseText
                  : '$speechBaseText $recognized';

          controller.value = TextEditingValue(
            text: newText,
            selection: TextSelection.collapsed(
              offset: newText.length,
            ),
          );

          setState(() {});
        },
      );

      if (mounted) {
        setState(() => isListening = true);
      }
    } catch (e) {
      if (!mounted) return;

      setState(() => isListening = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('شروع میکروفن ناموفق بود: $e')),
      );
    }
  }

  // ------------------------------------------------
  // SEND MESSAGE
  // ------------------------------------------------

  Future<void> sendMessage() async {
    final question = controller.text.trim();

    if (question.isEmpty || loading || current == null) return;

    if (speech.isListening) {
      await speech.stop();
    }

    if (!mounted) return;

    setState(() => isListening = false);

    final conversation = current!;
    controller.clear();

    setState(() {
      conversation.messages.add(
        ChatMessage(text: question, isUser: true),
      );

      if (conversation.title == 'گفتگوی جدید') {
        conversation.title = question.length > 35
            ? '${question.substring(0, 35)}...'
            : question;
      }

      loading = true;
    });

    await saveLocalData();
    scrollToBottom();

    try {
      final messages = conversation.messages
          .map(
            (m) => {
              'role': m.isUser ? 'user' : 'assistant',
              'content': m.text,
            },
          )
          .toList();

      final headers = <String, String>{
        'Content-Type': 'application/json',
      };

      if (loggedIn && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }

      final response = await http
          .post(
            Uri.parse('$workerUrl/${eduMode ? 'edu' : 'chat'}'),
            headers: headers,
            body: jsonEncode({
              'message': question,
              'messages': messages,
              'mode': eduMode ? 'edu' : 'chat',
              'conversation_id': conversation.id,
              'timezone': 'UTC',
            }),
          )
          .timeout(const Duration(seconds: 120));

      dynamic decoded;

      try {
        decoded = jsonDecode(response.body);
      } catch (_) {
        throw Exception('پاسخ نامعتبر از سرور دریافت شد.');
      }

      if (decoded is! Map) {
        throw Exception('پاسخ نامعتبر از سرور دریافت شد.');
      }

      final data = Map<String, dynamic>.from(decoded);

      if (response.statusCode == 401) {
        throw Exception(
          'نشست حساب معتبر نیست. از حساب خارج شو و دوباره وارد شو.',
        );
      }

      if (response.statusCode != 200 || data['success'] == false) {
        throw Exception(
          data['error']?.toString() ?? 'خطا در دریافت پاسخ',
        );
      }

      final answer = data['response'] ??
          data['reply'] ??
          data['content'] ??
          '';

      if (answer.toString().trim().isEmpty) {
        throw Exception('پاسخ خالی از سرور دریافت شد.');
      }

      // Worker may return a new conversation ID.
      final serverConversationId =
          data['conversation_id']?.toString() ?? '';

      if (serverConversationId.isNotEmpty) {
        conversation.id = serverConversationId;
      }

      if (!mounted) return;

      setState(() {
        conversation.messages.add(
          ChatMessage(
            text: answer.toString(),
            isUser: false,
          ),
        );
      });
    } catch (e) {
      if (!mounted) return;

      final errorText = e.toString().replaceFirst('Exception: ', '');

      setState(() {
        conversation.messages.add(
          ChatMessage(
            text: 'خطا: $errorText',
            isUser: false,
          ),
        );
      });
    } finally {
      if (mounted) {
        setState(() => loading = false);
        await saveLocalData();
        scrollToBottom();
      }
    }
  }

  void scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;

      scrollController.animateTo(
        scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  // ------------------------------------------------
  // APPEARANCE
  // ------------------------------------------------

  void showAppearance() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, updateSheet) {
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'ظاهر برنامه',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 18),
                const Text('رنگ برنامه'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 16,
                  children: [
                    colorOption(
                      const Color(0xFF2878E7),
                      'آبی',
                      updateSheet,
                    ),
                    colorOption(
                      const Color(0xFFE85D9E),
                      'صورتی',
                      updateSheet,
                    ),
                    colorOption(
                      const Color(0xFFE5B52B),
                      'زرد',
                      updateSheet,
                    ),
                    colorOption(
                      const Color(0xFF269B65),
                      'سبز',
                      updateSheet,
                    ),
                  ],
                ),
                const Divider(height: 32),
                const Text('حالت نمایش'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('☀️ روز'),
                      selected: Theme.of(context).brightness ==
                          Brightness.light,
                      onSelected: (_) {
                        widget.onThemeChanged(ThemeMode.light);
                        updateSheet(() {});
                      },
                    ),
                    ChoiceChip(
                      label: const Text('🌙 شب'),
                      selected: Theme.of(context).brightness ==
                          Brightness.dark,
                      onSelected: (_) {
                        widget.onThemeChanged(ThemeMode.dark);
                        updateSheet(() {});
                      },
                    ),
                    ChoiceChip(
                      label: const Text('خودکار'),
                      selected: false,
                      onSelected: (_) {
                        widget.onThemeChanged(ThemeMode.system);
                        updateSheet(() {});
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 20),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget colorOption(
    Color color,
    String name,
    StateSetter updateSheet,
  ) {
    return InkWell(
      onTap: () {
        widget.onColorChanged(color);
        updateSheet(() {});
      },
      child: Column(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: color,
            child: widget.accent.toARGB32() == color.toARGB32()
                ? const Icon(Icons.check, color: Colors.white)
                : null,
          ),
          const SizedBox(height: 5),
          Text(name),
        ],
      ),
    );
  }

  // ------------------------------------------------
  // ACCOUNT UI
  // ------------------------------------------------

  void showAccount() {
    final userController = TextEditingController();
    final passController = TextEditingController();

    bool register = false;
    bool busy = false;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(loggedIn ? 'حساب کاربری' : 'حساب ARIA AI'),
          content: loggedIn
              ? Text('نام کاربری: $username')
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: userController,
                      textCapitalization: TextCapitalization.none,
                      decoration: const InputDecoration(
                        labelText: 'نام کاربری',
                      ),
                    ),
                    TextField(
                      controller: passController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'رمز عبور ۶ رقمی',
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => update(() => register = !register),
                      child: Text(
                        register
                            ? 'قبلاً حساب دارم؛ ورود'
                            : 'ساخت حساب جدید',
                      ),
                    ),
                    const Text(
                      'نام کاربری: ۳ تا ۳۰ حرف انگلیسی یا عدد\n'
                      'رمز عبور: دقیقاً ۶ رقم',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11),
                    ),
                  ],
                ),
          actions: [
            TextButton(
              onPressed: busy
                  ? null
                  : () => Navigator.pop(dialogContext),
              child: const Text('بستن'),
            ),
            if (loggedIn)
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        update(() => busy = true);

                        await logoutAccount();

                        if (dialogContext.mounted) {
                          Navigator.pop(dialogContext);
                        }
                      },
                child: const Text('خروج از حساب'),
              )
            else
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        final u = userController.text.trim();
                        final p = passController.text;

                        if (!RegExp(r'^[a-zA-Z0-9_.-]{3,30}$')
                                .hasMatch(u) ||
                            !RegExp(r'^\d{6}$').hasMatch(p)) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'نام کاربری یا رمز عبور معتبر نیست.',
                              ),
                            ),
                          );
                          return;
                        }

                        update(() => busy = true);

                        try {
                          final response = await http
                              .post(
                                Uri.parse(
                                  '$workerUrl/auth/'
                                  '${register ? 'register' : 'login'}',
                                ),
                                headers: {
                                  'Content-Type': 'application/json',
                                },
                                body: jsonEncode({
                                  'username': u,
                                  'password': p,
                                }),
                              )
                              .timeout(const Duration(seconds: 30));

                          final decoded = jsonDecode(response.body);

                          if (decoded is! Map) {
                            throw Exception('پاسخ نامعتبر سرور');
                          }

                          final data =
                              Map<String, dynamic>.from(decoded);

                          if (response.statusCode != 200 ||
                              data['success'] != true) {
                            throw Exception(
                              data['error']?.toString() ??
                                  'ورود یا ثبت‌نام ناموفق بود.',
                            );
                          }

                          final newToken =
                              data['token']?.toString() ?? '';

                          final userData = data['user'];

                          final actualUsername = userData is Map
                              ? userData['username']?.toString() ?? u
                              : u;

                          if (newToken.isEmpty) {
                            throw Exception('توکن ورود دریافت نشد.');
                          }

                          await activateAccount(
                            newToken: newToken,
                            newUsername: actualUsername,
                          );

                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext);
                          }

                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  register
                                      ? 'حساب با موفقیت ساخته شد.'
                                      : 'با موفقیت وارد حساب شدی.',
                                ),
                              ),
                            );
                          }
                        } catch (e) {
                          if (dialogContext.mounted) {
                            ScaffoldMessenger.of(dialogContext)
                                .showSnackBar(
                              SnackBar(
                                content: Text(
                                  'خطا: ${e.toString().replaceFirst('Exception: ', '')}',
                                ),
                              ),
                            );
                          }
                        } finally {
                          if (dialogContext.mounted) {
                            update(() => busy = false);
                          }
                        }
                      },
                child: Text(
                  busy
                      ? 'لطفاً صبر کن...'
                      : register
                          ? 'ثبت‌نام'
                          : 'ورود',
                ),
              ),
          ],
        ),
      ),
    ).whenComplete(() {
      userController.dispose();
      passController.dispose();
    });
  }

  // ------------------------------------------------
  // HISTORY
  // ------------------------------------------------

  void showHistory() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  const Text(
                    'تاریخچه گفتگوها',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (loggedIn)
                    const Text(
                      'گفتگوهای این دستگاه؛ ذخیره پیام‌ها در حساب فعال است.',
                      style: TextStyle(fontSize: 11),
                      textAlign: TextAlign.center,
                    ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: conversations.length,
                itemBuilder: (context, index) {
                  final item = conversations[index];

                  return ListTile(
                    leading: Icon(
                      item.pinned
                          ? Icons.push_pin
                          : Icons.chat_bubble_outline,
                    ),
                    title: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text('${item.messages.length} پیام'),
                    onTap: () => openConversation(item),
                    trailing: PopupMenuButton<String>(
                      onSelected: (value) async {
                        if (value == 'rename') {
                          await renameConversation(item);
                        } else if (value == 'delete') {
                          await deleteConversation(item);
                        } else if (value == 'pin') {
                          setState(() {
                            item.pinned = !item.pinned;
                            conversations.sort((a, b) {
                              if (a.pinned == b.pinned) return 0;
                              return a.pinned ? -1 : 1;
                            });
                          });
                          await saveLocalData();
                        }
                      },
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'rename',
                          child: Text('تغییر نام'),
                        ),
                        PopupMenuItem(
                          value: 'pin',
                          child: Text(
                            item.pinned
                                ? 'برداشتن سنجاق'
                                : 'سنجاق گفتگو',
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('حذف گفتگو'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------
  // DISPOSE
  // ------------------------------------------------

  @override
  void dispose() {
    speech.cancel();
    controller.dispose();
    scrollController.dispose();
    super.dispose();
  }

  // ------------------------------------------------
  // MAIN UI
  // ------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final messages = current?.messages ?? [];

    if (initializing) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    return Scaffold(
      drawer: Drawer(
        child: SafeArea(
          child: Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(22),
                color: widget.accent,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.auto_awesome,
                      color: Colors.white,
                      size: 42,
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'ARIA AI',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 23,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Text(
                      'دستیار هوشمند شما',
                      style: TextStyle(color: Colors.white),
                    ),
                    if (loggedIn)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'حساب: $username',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.add_comment_outlined),
                title: const Text('گفتگوی جدید'),
                onTap: () {
                  Navigator.pop(context);
                  newConversation();
                },
              ),
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('تاریخچه گفتگوها'),
                onTap: () {
                  Navigator.pop(context);
                  showHistory();
                },
              ),
              ListTile(
                leading: const Icon(Icons.school_outlined),
                title: const Text('آموزش و یادگیری'),
                trailing: Switch(
                  value: eduMode,
                  onChanged: (value) {
                    setState(() => eduMode = value);
                    Navigator.pop(context);
                  },
                ),
              ),
              ListTile(
                leading: const Icon(Icons.palette_outlined),
                title: const Text('رنگ و ظاهر برنامه'),
                onTap: () {
                  Navigator.pop(context);
                  showAppearance();
                },
              ),
              ListTile(
                leading: const Icon(Icons.account_circle_outlined),
                title: Text(
                  loggedIn ? 'حساب کاربری ($username)' : 'ورود / ثبت‌نام',
                ),
                onTap: () {
                  Navigator.pop(context);
                  showAccount();
                },
              ),

              // ------------------------------------------------
              // ARIA CHAT WEBSITE MENU
              // ------------------------------------------------

              ListTile(
                leading: const Icon(Icons.chat_bubble_outline),
                title: const Text('ARIA Chat'),
                subtitle: const Text('ورود به پیام‌رسان ARIA Chat'),
                trailing: const Icon(
                  Icons.open_in_new,
                  size: 18,
                ),
                onTap: openAriaChat,
              ),

              const Divider(),
              const Spacer(),
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'ARIA AI • Official ARIA Chat',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        leading: Builder(
          builder: (context) => IconButton(
            icon: const Icon(Icons.menu),
            onPressed: () => Scaffold.of(context).openDrawer(),
          ),
        ),
        title: const Text(
          'ARIA AI',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'گفتگوی جدید',
            icon: const Icon(Icons.add),
            onPressed: newConversation,
          ),
          IconButton(
            tooltip: 'ظاهر برنامه',
            icon: const Icon(Icons.palette_outlined),
            onPressed: showAppearance,
          ),
        ],
      ),
      body: Column(
        children: [
          if (eduMode)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              color: widget.accent.withAlpha(35),
              child: const Text(
                'حالت آموزش و یادگیری فعال است',
                textAlign: TextAlign.center,
              ),
            ),
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.auto_awesome,
                          size: 60,
                          color: widget.accent,
                        ),
                        const SizedBox(height: 15),
                        const Text(
                          'سلام! من ARIA AI هستم.',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text('چطور می‌توانم کمکت کنم؟'),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: scrollController,
                    padding: const EdgeInsets.all(12),
                    itemCount: messages.length + (loading ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == messages.length) {
                        return const Padding(
                          padding: EdgeInsets.all(16),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 10),
                              Text('ARIA AI در حال پاسخ‌گویی است...'),
                            ],
                          ),
                        );
                      }

                      final message = messages[index];

                      return Align(
                        alignment: message.isUser
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          constraints: BoxConstraints(
                            maxWidth:
                                MediaQuery.of(context).size.width * 0.88,
                          ),
                          margin: const EdgeInsets.symmetric(vertical: 6),
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: message.isUser
                                ? widget.accent
                                : Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: message.isUser
                              ? SelectableText(
                                  message.text,
                                  style: const TextStyle(
                                    color: Colors.white,
                                  ),
                                )
                              : MarkdownBody(
                                  data: message.text,
                                  selectable: true,
                                ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        hintText: isListening
                            ? 'در حال شنیدن صدای شما...'
                            : 'پیامت را بنویس...',
                        filled: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(25),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                  IconButton.filled(
                    tooltip: isListening
                        ? 'توقف میکروفن'
                        : 'صحبت کردن',
                    style: IconButton.styleFrom(
                      backgroundColor:
                          isListening ? Colors.red : widget.accent,
                    ),
                    onPressed: loading ? null : toggleMicrophone,
                    icon: Icon(
                      isListening
                          ? Icons.stop_rounded
                          : Icons.mic_rounded,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 5),
                  IconButton.filled(
                    tooltip: 'ارسال پیام',
                    onPressed: loading ? null : sendMessage,
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
