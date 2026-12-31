
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

const String workerUrl =
    'https://aria-ai-engine.arialivechat.workers.dev';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AriaAI());
}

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
  bool eduMode = false;
  bool loggedIn = false;

  bool speechInitialized = false;
  bool speechAvailable = false;
  bool isListening = false;

  String speechBaseText = '';
  String username = '';
  String token = '';

  @override
  void initState() {
    super.initState();
    loadLocalData();
  }

  Future<void> loadLocalData() async {
    final prefs = await SharedPreferences.getInstance();

    final raw = prefs.getString('aria_conversations');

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

    username = prefs.getString('aria_username') ?? '';
    token = prefs.getString('aria_token') ?? '';
    loggedIn = token.isNotEmpty;

    if (conversations.isNotEmpty) {
      current = conversations.first;
    } else {
      final conversation = ChatConversation(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: 'گفتگوی جدید',
        messages: [],
      );

      conversations.add(conversation);
      current = conversation;

      await saveLocalData();
    }

    if (mounted) {
      setState(() {});
    }
  }

  Future<void> saveLocalData() async {
    final prefs = await SharedPreferences.getInstance();

    await prefs.setString(
      'aria_conversations',
      jsonEncode(
        conversations.map((e) => e.toJson()).toList(),
      ),
    );
  }

  void newConversation() {
    final conversation = ChatConversation(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: 'گفتگوی جدید',
      messages: [],
    );

    setState(() {
      conversations.insert(0, conversation);
      current = conversation;
    });

    saveLocalData();
  }

  // =========================
  // Microphone and speech input
  // =========================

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
                content: Text(
                  'خطای میکروفن: ${error.errorMsg}',
                ),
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
        (locale) => locale.localeId
            .toLowerCase()
            .startsWith('fa'),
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
        SnackBar(
          content: Text('شروع میکروفن ناموفق بود: $e'),
        ),
      );
    }
  }

  Future<void> sendMessage() async {
    final question = controller.text.trim();

    if (question.isEmpty || loading || current == null) return;

    if (speech.isListening) {
      await speech.stop();
    }

    if (!mounted) return;

    setState(() {
      isListening = false;
    });

    final conversation = current!;

    controller.clear();

    setState(() {
      conversation.messages.add(
        ChatMessage(
          text: question,
          isUser: true,
        ),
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

      final response = await http
          .post(
            Uri.parse(
              '$workerUrl/${eduMode ? 'edu' : 'chat'}',
            ),
            headers: {
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'message': question,
              'messages': messages,
              'mode': eduMode ? 'edu' : 'chat',
            }),
          )
          .timeout(
            const Duration(seconds: 90),
          );

      final data = jsonDecode(response.body);

      if (data is! Map) {
        throw Exception('پاسخ نامعتبر از سرور');
      }

      if (response.statusCode != 200 ||
          data['success'] == false) {
        throw Exception(
          data['error']?.toString() ??
              'خطا در دریافت پاسخ',
        );
      }

      final answer = data['response'] ??
          data['reply'] ??
          data['content'] ??
          '';

      if (answer.toString().trim().isEmpty) {
        throw Exception('پاسخ خالی از سرور دریافت شد');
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

      setState(() {
        conversation.messages.add(
          ChatMessage(
            text:
                'ارتباط با ARIA AI ناموفق بود.\n'
                'لطفاً اتصال اینترنت را بررسی و دوباره تلاش کن.',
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
        id: DateTime.now().microsecondsSinceEpoch.toString(),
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
                      selected:
                          widgetThemeMode == ThemeMode.light,
                      onSelected: (_) {
                        widget.onThemeChanged(
                          ThemeMode.light,
                        );
                        updateSheet(() {});
                      },
                    ),
                    ChoiceChip(
                      label: const Text('🌙 شب'),
                      selected:
                          widgetThemeMode == ThemeMode.dark,
                      onSelected: (_) {
                        widget.onThemeChanged(
                          ThemeMode.dark,
                        );
                        updateSheet(() {});
                      },
                    ),
                    ChoiceChip(
                      label: const Text('خودکار'),
                      selected:
                          widgetThemeMode == ThemeMode.system,
                      onSelected: (_) {
                        widget.onThemeChanged(
                          ThemeMode.system,
                        );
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

  ThemeMode get widgetThemeMode {
    final brightness = Theme.of(context).brightness;

    if (brightness == Brightness.light) {
      return ThemeMode.light;
    }

    return ThemeMode.dark;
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
            child: widget.accent.toARGB32() ==
                    color.toARGB32()
                ? const Icon(
                    Icons.check,
                    color: Colors.white,
                  )
                : null,
          ),
          const SizedBox(height: 5),
          Text(name),
        ],
      ),
    );
  }

  void showAccount() {
    final userController = TextEditingController();
    final passController = TextEditingController();

    bool register = false;
    bool busy = false;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(
            loggedIn ? 'حساب کاربری' : 'حساب ARIA AI',
          ),
          content: loggedIn
              ? Text('نام کاربری: $username')
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: userController,
                      decoration: const InputDecoration(
                        labelText: 'نام کاربری',
                      ),
                    ),
                    TextField(
                      controller: passController,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'رمز عبور',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () {
                        update(() => register = !register);
                      },
                      child: Text(
                        register
                            ? 'قبلاً حساب دارم؛ ورود'
                            : 'ساخت حساب جدید',
                      ),
                    ),
                    const Text(
                      'اتصال ورود و ثبت‌نام به مسیرهای احراز هویت Worker نیاز دارد.',
                      style: TextStyle(fontSize: 11),
                    ),
                  ],
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('بستن'),
            ),
            if (loggedIn)
              FilledButton(
                onPressed: () async {
                  final prefs =
                      await SharedPreferences.getInstance();

                  await prefs.remove('aria_token');
                  await prefs.remove('aria_username');

                  if (!mounted) return;

                  setState(() {
                    loggedIn = false;
                    username = '';
                    token = '';
                  });

                  if (dialogContext.mounted) {
                    Navigator.pop(dialogContext);
                  }
                },
                child: const Text('خروج'),
              )
            else
              FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        final u = userController.text.trim();
                        final p = passController.text;

                        if (u.isEmpty || p.isEmpty) {
                          return;
                        }

                        update(() => busy = true);

                        try {
                          final response = await http.post(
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
                          );

                          final data = jsonDecode(response.body);

                          if (response.statusCode != 200 ||
                              data is! Map ||
                              data['success'] != true) {
                            throw Exception(
                              data is Map
                                  ? data['error'] ??
                                      'ورود یا ثبت‌نام ناموفق بود'
                                  : 'پاسخ نامعتبر سرور',
                            );
                          }

                          final newToken =
                              data['token']?.toString() ?? '';

                          if (newToken.isEmpty) {
                            throw Exception(
                              'توکن ورود دریافت نشد',
                            );
                          }

                          final prefs =
                              await SharedPreferences.getInstance();

                          await prefs.setString(
                            'aria_token',
                            newToken,
                          );

                          await prefs.setString(
                            'aria_username',
                            u,
                          );

                          if (!mounted) return;

                          setState(() {
                            token = newToken;
                            username = u;
                            loggedIn = true;
                          });

                          if (dialogContext.mounted) {
                            Navigator.pop(dialogContext);
                          }
                        } catch (e) {
                          if (dialogContext.mounted) {
                            ScaffoldMessenger.of(
                              dialogContext,
                            ).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'ورود ناموفق بود: $e',
                                ),
                              ),
                            );
                          }
                        } finally {
                          update(() => busy = false);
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

  void showHistory() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.of(sheetContext).size.height * 0.7,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'تاریخچه گفتگوها',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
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
                    subtitle: Text(
                      '${item.messages.length} پیام',
                    ),
                    onTap: () {
                      setState(() => current = item);
                      Navigator.pop(sheetContext);
                    },
                    trailing: PopupMenuButton<String>(
                      onSelected: (value) async {
                        if (value == 'rename') {
                          await renameConversation(item);
                        } else if (value == 'delete') {
                          await deleteConversation(item);
                        } else if (value == 'pin') {
                          setState(() {
                            item.pinned = !item.pinned;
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

  @override
  void dispose() {
    speech.cancel();
    controller.dispose();
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final messages = current?.messages ?? [];

    return Scaffold(
      drawer: Drawer(
        child: SafeArea(
          child: Column(
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(22),
                color: widget.accent,
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.auto_awesome,
                      color: Colors.white,
                      size: 42,
                    ),
                    SizedBox(height: 10),
                    Text(
                      'ARIA AI',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 23,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'دستیار هوشمند شما',
                      style: TextStyle(
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(
                  Icons.add_comment_outlined,
                ),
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
                leading: const Icon(
                  Icons.school_outlined,
                ),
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
                leading: const Icon(
                  Icons.palette_outlined,
                ),
                title: const Text('رنگ و ظاهر برنامه'),
                onTap: () {
                  Navigator.pop(context);
                  showAppearance();
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.account_circle_outlined,
                ),
                title: const Text('حساب کاربری'),
                onTap: () {
                  Navigator.pop(context);
                  showAccount();
                },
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
            onPressed: () {
              Scaffold.of(context).openDrawer();
            },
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
                        const Text(
                          'چطور می‌توانم کمکت کنم؟',
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: scrollController,
                    padding: const EdgeInsets.all(12),
                    itemCount:
                        messages.length + (loading ? 1 : 0),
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
                              Text(
                                'ARIA AI در حال پاسخ‌گویی است...',
                              ),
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
                                MediaQuery.of(context).size.width *
                                    0.88,
                          ),
                          margin: const EdgeInsets.symmetric(
                            vertical: 6,
                          ),
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: message.isUser
                                ? widget.accent
                                : Theme.of(context)
                                    .colorScheme
                                    .surfaceContainerHighest,
                            borderRadius:
                                BorderRadius.circular(16),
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
              padding: const EdgeInsets.fromLTRB(
                10,
                6,
                10,
                10,
              ),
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
                          borderRadius:
                              BorderRadius.circular(25),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding:
                            const EdgeInsets.symmetric(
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
                      backgroundColor: isListening
                          ? Colors.red
                          : widget.accent,
                    ),
                    onPressed:
                        loading ? null : toggleMicrophone,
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
