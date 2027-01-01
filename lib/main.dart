import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:url_launcher/url_launcher.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_picker/file_picker.dart';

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
      time: DateTime.tryParse(json['time']?.toString() ?? '') ??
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
          .map((m) => ChatMessage.fromJson(
                Map<String, dynamic>.from(m),
              ))
          .toList(),
      pinned: json['pinned'] == true,
    );
  }
}

// --------------------------------------------------
// HTTP API
// --------------------------------------------------

class AriaApi {
  static Map<String, dynamic> decodeResponse(
    http.Response response,
  ) {
    dynamic decoded;

    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      throw Exception(
        'پاسخ سرور قابل خواندن نیست. لطفاً دوباره تلاش کن.',
      );
    }

    if (decoded is! Map) {
      throw Exception('ساختار پاسخ سرور معتبر نیست.');
    }

    final data = Map<String, dynamic>.from(decoded);

    if (response.statusCode == 401) {
      throw Exception(
        'نشست حساب معتبر نیست. دوباره وارد حساب شو.',
      );
    }

    if (response.statusCode == 429) {
      throw Exception(
        data['error']?.toString() ??
            'تعداد درخواست‌ها زیاد است. کمی بعد تلاش کن.',
      );
    }

    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        data['success'] == false) {
      throw Exception(
        data['error']?.toString() ??
            'خطای سرور (${response.statusCode})',
      );
    }

    return data;
  }

  static Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body, {
    String token = '',
    Duration timeout = const Duration(seconds: 150),
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      'Accept': 'application/json',
    };

    if (token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }

    final uri = Uri.parse('$workerUrl$path');

    try {
      final response = await http
          .post(
            uri,
            headers: headers,
            body: utf8.encode(jsonEncode(body)),
          )
          .timeout(timeout);

      return decodeResponse(response);
    } on TimeoutException {
      throw Exception(
        'زمان پاسخ‌گویی سرور تمام شد. اینترنت را بررسی کن و دوباره تلاش کن.',
      );
    } on SocketException {
      throw Exception(
        'اتصال اینترنت برقرار نیست یا سرور در دسترس نیست.',
      );
    } on http.ClientException {
      throw Exception(
        'ارتباط با سرور قطع شد. اتصال اینترنت یا VPN را بررسی کن.',
      );
    } on FormatException {
      throw Exception('اطلاعات ارسالی یا دریافتی معتبر نیست.');
    } catch (e) {
      if (e is Exception) rethrow;
      throw Exception('خطای ناشناخته در ارتباط با سرور.');
    }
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
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: AriaHome(
          accent: accent,
          onColorChanged: changeColor,
          onThemeChanged: changeTheme,
        ),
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
  final ImagePicker imagePicker = ImagePicker();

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

  Uint8List? attachmentBytes;
  String? attachmentName;
  String? attachmentMime;
  bool attachmentIsImage = false;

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

  // --------------------------------------------------
  // HELPERS
  // --------------------------------------------------

  void showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String createConversationId() {
    return DateTime.now().microsecondsSinceEpoch.toString();
  }

  String cleanError(Object error) {
    return error.toString().replaceFirst('Exception: ', '');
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

  String getAnswer(Map<String, dynamic> data) {
    final value = data['response'] ??
        data['reply'] ??
        data['content'] ??
        data['text'];

    if (value is String && value.trim().isNotEmpty) {
      return value.trim();
    }

    throw Exception('پاسخ خالی از سرور دریافت شد.');
  }

  // فقط پیام‌های معتبر کاربر و پاسخ‌های واقعی دستیار
  // پیام‌های خطا به Worker ارسال نمی‌شوند.
  List<Map<String, dynamic>> buildApiMessages(
    ChatConversation conversation,
  ) {
    final validMessages = conversation.messages.where((m) {
      final text = m.text.trim();

      if (text.isEmpty) return false;

      // پیام‌های خطای محلی نباید وارد تاریخچه سرور شوند.
      if (!m.isUser && text.startsWith('خطا:')) {
        return false;
      }

      return true;
    }).toList();

    final lastMessages = validMessages.length > 20
        ? validMessages.sublist(validMessages.length - 20)
        : validMessages;

    return lastMessages.map((m) {
      final content = m.text.trim();
      final safeContent = content.length > 8000
          ? content.substring(0, 8000)
          : content;

      return <String, dynamic>{
        'role': m.isUser ? 'user' : 'assistant',
        'content': safeContent,
      };
    }).toList();
  }

  // --------------------------------------------------
  // WEBSITE
  // --------------------------------------------------

  Future<void> openAriaChat() async {
    Navigator.pop(context);

    final uri = Uri.parse('https://arialivechat.github.io/');

    try {
      final opened = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );

      if (!opened) {
        showMessage('باز کردن سایت ARIA Chat ممکن نشد.');
      }
    } catch (_) {
      showMessage('خطا در باز کردن سایت ARIA Chat');
    }
  }

  // --------------------------------------------------
  // ACCOUNT SESSION
  // --------------------------------------------------

  Future<void> loadLocalData() async {
    try {
      token = await secureStorage.read(key: 'aria_token') ?? '';

      if (token.isNotEmpty) {
        try {
          final data = await AriaApi.post(
            '/auth/me',
            {},
            token: token,
            timeout: const Duration(seconds: 25),
          );

          final user = data['user'];

          if (user is Map) {
            username = user['username']?.toString() ?? '';
            loggedIn = username.isNotEmpty;
          } else {
            await clearLocalSession();
          }
        } catch (e) {
          final error = cleanError(e);

          if (error.contains('نشست حساب معتبر نیست')) {
            await clearLocalSession();
          } else {
            final prefs = await SharedPreferences.getInstance();
            username = prefs.getString('aria_username') ?? '';
            loggedIn = username.isNotEmpty;
          }
        }
      }

      if (!loggedIn) username = '';

      await loadConversations();

      if (conversations.isEmpty) {
        createInitialConversation();
        await saveLocalData();
      } else {
        current = conversations.first;
      }
    } catch (_) {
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
            .map((e) => ChatConversation.fromJson(
                  Map<String, dynamic>.from(e),
                ))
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
      jsonEncode(conversations.map((e) => e.toJson()).toList()),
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

    if (mounted) setState(() {});
  }

  Future<void> logoutAccount() async {
    final oldToken = token;

    try {
      if (oldToken.isNotEmpty) {
        await AriaApi.post(
          '/auth/logout',
          {},
          token: oldToken,
          timeout: const Duration(seconds: 15),
        );
      }
    } catch (_) {}

    await clearLocalSession();
    await loadConversations();

    if (conversations.isEmpty) {
      createInitialConversation();
      await saveLocalData();
    }

    if (mounted) setState(() {});
  }

  // --------------------------------------------------
  // CONVERSATIONS
  // --------------------------------------------------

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
    scrollToBottom();
  }

  Future<void> deleteConversation(ChatConversation conversation) async {
    setState(() {
      conversations.remove(conversation);

      if (current == conversation) {
        current = conversations.isNotEmpty ? conversations.first : null;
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

  Future<void> renameConversation(ChatConversation conversation) async {
    final textController = TextEditingController(text: conversation.title);

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تغییر نام گفتگو'),
        content: TextField(
          controller: textController,
          autofocus: true,
          textDirection: TextDirection.rtl,
          decoration: const InputDecoration(hintText: 'نام گفتگو'),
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

  // --------------------------------------------------
  // ATTACHMENTS
  // --------------------------------------------------

  void showAttachmentMenu() {
    if (loading) return;

    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'افزودن پیوست',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('انتخاب عکس'),
                subtitle: const Text('PNG، JPG و WebP'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  pickImage();
                },
              ),
              ListTile(
                leading: const Icon(Icons.insert_drive_file_outlined),
                title: const Text('انتخاب فایل متنی'),
                subtitle: const Text('TXT، MD، CSV، JSON و کد'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  pickTextFile();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> pickImage() async {
    try {
      final XFile? image = await imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 1800,
        maxHeight: 1800,
      );

      if (image == null) return;

      final bytes = await image.readAsBytes();

      if (bytes.length > 5 * 1024 * 1024) {
        showMessage('حجم عکس باید کمتر از ۵ مگابایت باشد.');
        return;
      }

      final extension = image.name.toLowerCase();
      String mime = 'image/jpeg';

      if (extension.endsWith('.png')) {
        mime = 'image/png';
      } else if (extension.endsWith('.webp')) {
        mime = 'image/webp';
      }

      if (!mounted) return;

      setState(() {
        attachmentBytes = bytes;
        attachmentName = image.name;
        attachmentMime = mime;
        attachmentIsImage = true;
      });
    } catch (e) {
      showMessage('انتخاب عکس ناموفق بود: ${cleanError(e)}');
    }
  }

  Future<void> pickTextFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: [
          'txt',
          'md',
          'csv',
          'json',
          'html',
          'js',
          'css',
          'log',
          'yaml',
          'yml',
          'xml',
        ],
        withData: true,
        allowMultiple: false,
      );

      if (result == null || result.files.isEmpty) return;

      final file = result.files.first;
      final bytes = file.bytes;

      if (bytes == null || bytes.isEmpty) {
        showMessage('محتوای فایل قابل خواندن نیست.');
        return;
      }

      if (bytes.length > 100 * 1024) {
        showMessage('حجم فایل متنی نباید بیشتر از ۱۰۰ کیلوبایت باشد.');
        return;
      }

      if (!mounted) return;

      setState(() {
        attachmentBytes = bytes;
        attachmentName = file.name;
        attachmentMime = 'text/plain';
        attachmentIsImage = false;
      });
    } catch (e) {
      showMessage('انتخاب فایل ناموفق بود: ${cleanError(e)}');
    }
  }

  void removeAttachment() {
    setState(() {
      attachmentBytes = null;
      attachmentName = null;
      attachmentMime = null;
      attachmentIsImage = false;
    });
  }

  // --------------------------------------------------
  // MICROPHONE - TEXT DICTATION
  // --------------------------------------------------

  Future<void> toggleMicrophone() async {
    if (loading) return;

    if (speech.isListening) {
      await speech.stop();
      if (mounted) setState(() => isListening = false);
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
            showMessage('خطای میکروفن: ${error.errorMsg}');
          },
        );

        speechInitialized = true;
      }

      if (!speechAvailable) {
        showMessage('تشخیص گفتار در دستگاه در دسترس نیست.');
        return;
      }

      final locales = await speech.locales();

      final persianLocales = locales.where(
        (locale) => locale.localeId.toLowerCase().startsWith('fa'),
      );

      final selectedLocale = persianLocales.isNotEmpty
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
            selection: TextSelection.collapsed(offset: newText.length),
          );
        },
      );

      if (mounted) setState(() => isListening = true);
    } catch (e) {
      if (!mounted) return;

      setState(() => isListening = false);
      showMessage('شروع میکروفن ناموفق بود: ${cleanError(e)}');
    }
  }

  // --------------------------------------------------
  // API REQUESTS
  // --------------------------------------------------

  Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body,
  ) {
    return AriaApi.post(
      path,
      body,
      token: loggedIn ? token : '',
    );
  }

  // --------------------------------------------------
  // VOICE MESSAGE
  // --------------------------------------------------

  Future<String> sendVoiceMessage(String question) async {
    if (loading || current == null) {
      throw Exception('لطفاً کمی صبر کن.');
    }

    final conversation = current!;
    final text = question.trim();

    if (text.isEmpty) {
      throw Exception('صدایی دریافت نشد.');
    }

    setState(() {
      conversation.messages.add(
        ChatMessage(text: text, isUser: true),
      );

      if (conversation.title == 'گفتگوی جدید') {
        conversation.title = text.length > 35
            ? '${text.substring(0, 35)}...'
            : text;
      }

      loading = true;
    });

    await saveLocalData();
    scrollToBottom();

    try {
      final messages = buildApiMessages(conversation);

      final data = await postJson(
        eduMode ? '/edu' : '/chat',
        {
          'message': text,
          'messages': messages,
          'mode': eduMode ? 'edu' : 'chat',
          'conversation_id': conversation.id,
          'timezone': 'Asia/Tehran',
        },
      );

      final answer = getAnswer(data);

      final serverId = data['conversation_id']?.toString() ?? '';

      if (serverId.isNotEmpty) {
        conversation.id = serverId;
      }

      if (mounted) {
        setState(() {
          conversation.messages.add(
            ChatMessage(text: answer, isUser: false),
          );
        });
      }

      await saveLocalData();
      scrollToBottom();

      return answer;
    } catch (e) {
      if (mounted) {
        setState(() {
          conversation.messages.add(
            ChatMessage(
              text: 'خطا: ${cleanError(e)}',
              isUser: false,
            ),
          );
        });

        await saveLocalData();
      }

      rethrow;
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  // --------------------------------------------------
  // SEND TEXT / IMAGE / FILE
  // --------------------------------------------------

  Future<void> sendMessage() async {
    final question = controller.text.trim();
    final hasAttachment = attachmentBytes != null;

    if ((question.isEmpty && !hasAttachment) ||
        loading ||
        current == null) {
      return;
    }

    if (speech.isListening) {
      await speech.stop();
    }

    if (!mounted) return;

    setState(() => isListening = false);

    final conversation = current!;
    final selectedBytes = attachmentBytes;
    final selectedName = attachmentName;
    final selectedMime = attachmentMime;
    final selectedIsImage = attachmentIsImage;

    final userText = hasAttachment
        ? '${question.isEmpty ? '' : '$question\n\n'}'
            '${selectedIsImage ? '📷 عکس: ' : '📎 فایل: '}$selectedName'
        : question;

    controller.clear();

    setState(() {
      conversation.messages.add(
        ChatMessage(text: userText, isUser: true),
      );

      if (conversation.title == 'گفتگوی جدید') {
        conversation.title = userText.length > 35
            ? '${userText.substring(0, 35)}...'
            : userText;
      }

      loading = true;

      attachmentBytes = null;
      attachmentName = null;
      attachmentMime = null;
      attachmentIsImage = false;
    });

    await saveLocalData();
    scrollToBottom();

    try {
      Map<String, dynamic> data;

      if (hasAttachment && selectedBytes != null) {
        if (selectedIsImage) {
          final mime = selectedMime ?? 'image/jpeg';

          final imageData =
              'data:$mime;base64,${base64Encode(selectedBytes)}';

          data = await postJson(
            '/analyze-image',
            {
              'image': imageData,
              'prompt': question.isEmpty
                  ? 'این تصویر را با جزئیات دقیق توصیف کن و محتوای آن را تحلیل کن.'
                  : question,
            },
          );
        } else {
          final content = utf8.decode(
            selectedBytes,
            allowMalformed: true,
          );

          if (content.trim().isEmpty) {
            throw Exception('فایل محتوای متنی قابل خواندن ندارد.');
          }

          if (content.length > 30000) {
            throw Exception('متن فایل بیشتر از حد مجاز است.');
          }

          data = await postJson(
            '/file/analyze',
            {
              'content': content,
              'filename': selectedName ?? 'uploaded-file',
              'question': question.isEmpty
                  ? 'این فایل را بررسی، خلاصه و نکات مهم آن را توضیح بده.'
                  : question,
            },
          );
        }
      } else {
        final messages = buildApiMessages(conversation);

        data = await postJson(
          eduMode ? '/edu' : '/chat',
          {
            'message': question,
            'messages': messages,
            'mode': eduMode ? 'edu' : 'chat',
            'conversation_id': conversation.id,
            'timezone': 'Asia/Tehran',
          },
        );
      }

      final answer = getAnswer(data);

      final serverConversationId =
          data['conversation_id']?.toString() ?? '';

      if (serverConversationId.isNotEmpty) {
        conversation.id = serverConversationId;
      }

      if (!mounted) return;

      setState(() {
        conversation.messages.add(
          ChatMessage(
            text: answer,
            isUser: false,
          ),
        );
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        conversation.messages.add(
          ChatMessage(
            text: 'خطا: ${cleanError(e)}',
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

  // --------------------------------------------------
  // APPEARANCE
  // --------------------------------------------------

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
                          Theme.of(context).brightness == Brightness.light,
                      onSelected: (_) {
                        widget.onThemeChanged(ThemeMode.light);
                        updateSheet(() {});
                      },
                    ),
                    ChoiceChip(
                      label: const Text('🌙 شب'),
                      selected:
                          Theme.of(context).brightness == Brightness.dark,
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

  // --------------------------------------------------
  // ACCOUNT
  // --------------------------------------------------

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
                      textDirection: TextDirection.ltr,
                      textCapitalization: TextCapitalization.none,
                      decoration: const InputDecoration(
                        labelText: 'نام کاربری',
                      ),
                    ),
                    TextField(
                      controller: passController,
                      textDirection: TextDirection.ltr,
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
                          showMessage('نام کاربری یا رمز عبور معتبر نیست.');
                          return;
                        }

                        update(() => busy = true);

                        try {
                          final data = await AriaApi.post(
                            '/auth/${register ? 'register' : 'login'}',
                            {
                              'username': u,
                              'password': p,
                            },
                            timeout: const Duration(seconds: 35),
                          );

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

                          showMessage(
                            register
                                ? 'حساب با موفقیت ساخته شد.'
                                : 'با موفقیت وارد حساب شدی.',
                          );
                        } catch (e) {
                          if (dialogContext.mounted) {
                            ScaffoldMessenger.of(dialogContext)
                                .showSnackBar(
                              SnackBar(
                                content: Text('خطا: ${cleanError(e)}'),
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

  // --------------------------------------------------
  // HISTORY
  // --------------------------------------------------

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

  // --------------------------------------------------
  // MESSAGE BUBBLE
  // --------------------------------------------------

  Widget buildMessage(ChatMessage message) {
    final isUser = message.isUser;

    final markdownStyle = MarkdownStyleSheet.fromTheme(
      Theme.of(context),
    ).copyWith(
      p: const TextStyle(fontSize: 15, height: 1.65),
      h1: const TextStyle(fontSize: 23, fontWeight: FontWeight.bold),
      h2: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
      h3: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      listBullet: const TextStyle(fontSize: 15),
      blockquote: const TextStyle(fontSize: 14, height: 1.6),
    );

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.88,
        ),
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: isUser
              ? widget.accent
              : Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: isUser
            ? Directionality(
                textDirection: TextDirection.rtl,
                child: SelectableText(
                  message.text,
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    height: 1.6,
                  ),
                ),
              )
            : Directionality(
                textDirection: TextDirection.rtl,
                child: MarkdownBody(
                  data: message.text,
                  selectable: true,
                  styleSheet: markdownStyle,
                ),
              ),
      ),
    );
  }

  // --------------------------------------------------
  // DISPOSE
  // --------------------------------------------------

  @override
  void dispose() {
    speech.cancel();
    controller.dispose();
    scrollController.dispose();
    super.dispose();
  }

  // --------------------------------------------------
  // MAIN UI
  // --------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final messages = current?.messages ?? [];

    if (initializing) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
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
              ListTile(
                leading: const Icon(Icons.chat_bubble_outline),
                title: const Text('ARIA Chat'),
                subtitle: const Text('ورود به پیام‌رسان ARIA Chat'),
                trailing: const Icon(Icons.open_in_new, size: 18),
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
            tooltip: 'تماس صوتی با ARIA AI',
            icon: const Icon(Icons.call_rounded),
            onPressed: loading
                ? null
                : () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => VoiceCallPage(
                          accent: widget.accent,
                          username: loggedIn ? username : 'مهمان',
                          onSendVoiceMessage: sendVoiceMessage,
                        ),
                      ),
                    );
                  },
          ),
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

                      return buildMessage(messages[index]);
                    },
                  ),
          ),
          if (attachmentBytes != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  if (attachmentIsImage)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(
                        attachmentBytes!,
                        width: 54,
                        height: 54,
                        fit: BoxFit.cover,
                      ),
                    )
                  else
                    const Icon(Icons.insert_drive_file, size: 35),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      attachmentName ?? 'فایل انتخاب‌شده',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'حذف پیوست',
                    onPressed: loading ? null : removeAttachment,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'افزودن عکس یا فایل',
                    onPressed: loading ? null : showAttachmentMenu,
                    icon: const Icon(Icons.attach_file_rounded),
                  ),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 5,
                      textDirection: TextDirection.rtl,
                      textAlign: TextAlign.right,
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
                  const SizedBox(width: 4),
                  IconButton.filled(
                    tooltip: isListening ? 'توقف میکروفن' : 'صحبت کردن',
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
                  const SizedBox(width: 4),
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

// --------------------------------------------------
// ARIA AI VOICE CALL
// --------------------------------------------------

class VoiceCallPage extends StatefulWidget {
  final Color accent;
  final String username;
  final Future<String> Function(String) onSendVoiceMessage;

  const VoiceCallPage({
    super.key,
    required this.accent,
    required this.username,
    required this.onSendVoiceMessage,
  });

  @override
  State<VoiceCallPage> createState() => _VoiceCallPageState();
}

class _VoiceCallPageState extends State<VoiceCallPage> {
  final stt.SpeechToText speech = stt.SpeechToText();
  final FlutterTts tts = FlutterTts();

  bool initialized = false;
  bool available = false;
  bool listening = false;
  bool busy = false;
  bool muted = false;
  bool ended = false;
  bool ttsReady = false;

  String status = 'برای شروع صحبت، میکروفن را لمس کن';
  String recognizedText = '';
  String selectedGender = 'default';

  double pitch = 1.0;

  @override
  void initState() {
    super.initState();
    initializeTts();
  }

  Future<void> initializeTts() async {
    try {
      await tts.setLanguage('fa-IR');
      await tts.setSpeechRate(0.48);
      await tts.setPitch(1.0);
      await tts.awaitSpeakCompletion(true);

      ttsReady = true;

      if (mounted) {
        setState(() {
          status = 'آماده دریافت صدای شما';
        });
      }
    } catch (_) {
      ttsReady = false;

      if (mounted) {
        setState(() {
          status = 'صدای فارسی گوشی ممکن است نصب نباشد.';
        });
      }
    }
  }

  Future<void> setGender(String gender) async {
    selectedGender = gender;

    if (gender == 'female') {
      pitch = 1.15;
    } else if (gender == 'male') {
      pitch = 0.90;
    } else {
      pitch = 1.0;
    }

    try {
      await tts.setPitch(pitch);
    } catch (_) {}

    if (mounted) setState(() {});
  }

  Future<void> startListening() async {
    if (ended || busy || muted || listening) return;

    try {
      if (!initialized) {
        available = await speech.initialize(
          onStatus: (value) {
            if (!mounted || ended) return;

            setState(() {
              listening = value == 'listening';
            });
          },
          onError: (error) {
            if (!mounted || ended) return;

            setState(() {
              listening = false;
              status = 'خطای میکروفن: ${error.errorMsg}';
            });
          },
        );

        initialized = true;
      }

      if (!available) {
        if (mounted) {
          setState(() {
            status = 'تشخیص گفتار در گوشی در دسترس نیست.';
          });
        }
        return;
      }

      final locales = await speech.locales();

      final persian = locales.where(
        (e) => e.localeId.toLowerCase().startsWith('fa'),
      );

      final locale = persian.isNotEmpty
          ? persian.first.localeId
          : null;

      if (!mounted || ended) return;

      setState(() {
        recognizedText = '';
        status = 'گوش می‌دهم...';
        listening = true;
      });

      await speech.listen(
        localeId: locale,
        listenFor: const Duration(seconds: 60),
        pauseFor: const Duration(seconds: 4),
        onResult: (result) {
          if (!mounted || ended) return;

          final words = result.recognizedWords.trim();

          setState(() {
            recognizedText = words;
          });

          if (result.finalResult && words.isNotEmpty) {
            handleFinalSpeech(words);
          }
        },
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        listening = false;
        status = 'شروع میکروفن ناموفق بود: $e';
      });
    }
  }

  Future<void> handleFinalSpeech(String words) async {
    if (busy || ended || words.trim().isEmpty) return;

    setState(() {
      busy = true;
      listening = false;
      status = 'در حال ارسال پیام...';
    });

    await speech.stop();

    if (!mounted || ended) return;

    await sendToAria(words, alreadyBusy: true);
  }

  Future<void> sendToAria(
    String text, {
    bool alreadyBusy = false,
  }) async {
    if ((!alreadyBusy && busy) || ended || text.trim().isEmpty) {
      return;
    }

    if (!alreadyBusy) {
      setState(() {
        busy = true;
        listening = false;
      });
    }

    setState(() {
      status = 'ARIA AI در حال پاسخ‌گویی است...';
    });

    try {
      final answer = await widget.onSendVoiceMessage(text);

      if (!mounted || ended) return;

      if (!ttsReady) {
        throw Exception('صدای فارسی گوشی آماده نیست.');
      }

      setState(() {
        status = 'ARIA AI در حال صحبت است...';
      });

      final result = await tts.speak(answer);

      // در افزونه Flutter TTS، مقدار صفر نشانه خطاست.
      if (result == 0) {
        throw Exception('پخش پاسخ صوتی ناموفق بود.');
      }

      if (!mounted || ended) return;

      setState(() {
        status = 'پاسخ تمام شد. دوباره صحبت کن.';
      });
    } catch (e) {
      if (mounted && !ended) {
        setState(() {
          status = 'خطا: ${e.toString().replaceFirst('Exception: ', '')}';
        });
      }
    } finally {
      if (mounted && !ended) {
        setState(() => busy = false);
      }
    }

    if (!ended && !muted && mounted) {
      await Future.delayed(const Duration(milliseconds: 700));

      if (!ended && !muted && mounted) {
        await startListening();
      }
    }
  }

  Future<void> toggleMute() async {
    if (ended || busy) return;

    final newMuted = !muted;

    setState(() {
      muted = newMuted;
    });

    if (newMuted) {
      await speech.stop();
      await tts.stop();

      if (mounted) {
        setState(() {
          listening = false;
          status = 'میکروفن بی‌صدا شده است.';
        });
      }
    } else {
      setState(() {
        status = 'میکروفن فعال شد.';
      });

      await startListening();
    }
  }

  Future<void> endCall() async {
    if (ended) return;

    setState(() {
      ended = true;
      listening = false;
      status = 'تماس پایان یافت';
    });

    await speech.stop();
    await tts.stop();

    if (mounted) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    ended = true;
    speech.cancel();
    tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFF101827),
        appBar: AppBar(
          backgroundColor: const Color(0xFF101827),
          foregroundColor: Colors.white,
          title: const Text('تماس صوتی ARIA AI'),
          centerTitle: true,
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Spacer(),
                CircleAvatar(
                  radius: 65,
                  backgroundColor: widget.accent,
                  child: const Icon(
                    Icons.auto_awesome,
                    size: 65,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 25),
                const Text(
                  'ARIA AI',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 27,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.username,
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 35),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: listening ? 105 : 85,
                  height: listening ? 105 : 85,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: listening
                        ? Colors.red.withAlpha(45)
                        : widget.accent.withAlpha(35),
                  ),
                  child: Icon(
                    listening
                        ? Icons.mic
                        : busy
                            ? Icons.graphic_eq
                            : Icons.mic_none,
                    size: 43,
                    color: listening ? Colors.red : widget.accent,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  status,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                  ),
                ),
                if (recognizedText.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha(15),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      recognizedText,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        height: 1.6,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 30),
                const Text(
                  'انتخاب صدای پاسخ',
                  style: TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('خودکار'),
                      selected: selectedGender == 'default',
                      onSelected:
                          busy ? null : (_) => setGender('default'),
                    ),
                    ChoiceChip(
                      label: const Text('زن'),
                      selected: selectedGender == 'female',
                      onSelected:
                          busy ? null : (_) => setGender('female'),
                    ),
                    ChoiceChip(
                      label: const Text('مرد'),
                      selected: selectedGender == 'male',
                      onSelected:
                          busy ? null : (_) => setGender('male'),
                    ),
                  ],
                ),
                const Spacer(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    Column(
                      children: [
                        IconButton.filled(
                          onPressed: busy ? null : toggleMute,
                          style: IconButton.styleFrom(
                            backgroundColor: muted
                                ? Colors.orange
                                : Colors.white24,
                            fixedSize: const Size(58, 58),
                          ),
                          icon: Icon(
                            muted ? Icons.mic_off : Icons.mic,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'میکروفن',
                          style: TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                    Column(
                      children: [
                        IconButton.filled(
                          onPressed: busy || listening || muted
                              ? null
                              : startListening,
                          style: IconButton.styleFrom(
                            backgroundColor: widget.accent,
                            fixedSize: const Size(70, 70),
                          ),
                          icon: const Icon(
                            Icons.mic,
                            size: 32,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'صحبت کن',
                          style: TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                    Column(
                      children: [
                        IconButton.filled(
                          onPressed: endCall,
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.red,
                            fixedSize: const Size(58, 58),
                          ),
                          icon: const Icon(
                            Icons.call_end,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'پایان تماس',
                          style: TextStyle(color: Colors.white),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 25),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
