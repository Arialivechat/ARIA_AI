
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';

void main() {
  runApp(const AriaAIApp());
}

const String workerUrl =
    'https://aria-ai-engine.arialivechat.workers.dev';

class AriaAIApp extends StatelessWidget {
  const AriaAIApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ARIA AI',
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF101114),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF9B7BFF),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const ChatPage(),
    );
  }
}

class ChatMessage {
  final String text;
  final bool isUser;

  ChatMessage(this.text, this.isUser);
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController controller = TextEditingController();
  final ScrollController scrollController = ScrollController();

  final List<ChatMessage> messages = [];
  bool loading = false;
  String error = '';

  Future<void> sendMessage() async {
    final question = controller.text.trim();

    if (question.isEmpty || loading) return;

    setState(() {
      messages.add(ChatMessage(question, true));
      loading = true;
      error = '';
      controller.clear();
    });

    scrollToBottom();

    try {
      final response = await http
          .post(
            Uri.parse('$workerUrl/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'message': question,
              'messages': messages
                  .map((m) => {
                        'role': m.isUser ? 'user' : 'assistant',
                        'content': m.text,
                      })
                  .toList(),
            }),
          )
          .timeout(const Duration(seconds: 90));

      if (response.statusCode < 200 ||
          response.statusCode >= 300) {
        throw Exception('خطای سرور: ${response.statusCode}');
      }

      final data = jsonDecode(response.body);

      final answer = data['reply'] ??
          data['response'] ??
          data['content'] ??
          data['message'];

      if (answer == null || answer.toString().isEmpty) {
        throw Exception('پاسخ معتبری از سرور دریافت نشد.');
      }

      if (!mounted) return;

      setState(() {
        messages.add(ChatMessage(answer.toString(), false));
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        error = 'ارتباط با ARIA AI برقرار نشد.\n$e';
      });
    } finally {
      if (mounted) {
        setState(() => loading = false);
        scrollToBottom();
      }
    }
  }

  void scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scrollController.hasClients) {
        scrollController.animateTo(
          scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void newChat() {
    setState(() {
      messages.clear();
      error = '';
      loading = false;
    });
  }

  @override
  void dispose() {
    controller.dispose();
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: Drawer(
        backgroundColor: const Color(0xFF191A20),
        child: SafeArea(
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(24),
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome,
                        color: Color(0xFFB69AFF), size: 30),
                    SizedBox(width: 12),
                    Text('ARIA AI',
                        style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              ListTile(
                leading: const Icon(Icons.add_comment_outlined),
                title: const Text('گفت‌وگوی جدید'),
                onTap: () {
                  newChat();
                  Navigator.pop(context);
                },
              ),
              const Divider(),
              const ListTile(
                leading: Icon(Icons.history),
                title: Text('تاریخچه گفتگوها'),
              ),
              const Spacer(),
              const Padding(
                padding: EdgeInsets.all(18),
                child: Text('ARIA AI • نسخه 1.0.0',
                    style: TextStyle(color: Colors.white54)),
              ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101114),
        title: const Text(
          'ARIA AI',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'گفت‌وگوی جدید',
            onPressed: newChat,
            icon: const Icon(Icons.add_comment_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.auto_awesome,
                          size: 65,
                          color: Color(0xFFB69AFF),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'سلام! من ARIA AI هستم',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'امروز چطور می‌توانم کمکت کنم؟',
                          style: TextStyle(
                              color: Colors.grey.shade400),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: scrollController,
                    padding: const EdgeInsets.all(16),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final message = messages[index];

                      return Align(
                        alignment: message.isUser
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Container(
                          constraints: BoxConstraints(
                            maxWidth:
                                MediaQuery.of(context).size.width * .85,
                          ),
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: message.isUser
                                ? const Color(0xFF373044)
                                : const Color(0xFF202127),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: SelectableText(
                            message.text,
                            textDirection: TextDirection.rtl,
                            style: const TextStyle(
                              fontSize: 15,
                              height: 1.7,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (loading)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Row(
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 12),
                  Text('ARIA در حال پاسخ دادن است...'),
                ],
              ),
            ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Text(error,
                  style: const TextStyle(color: Colors.redAccent)),
            ),
          SafeArea(
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 5,
                      textDirection: TextDirection.rtl,
                      onSubmitted: (_) => sendMessage(),
                      decoration: InputDecoration(
                        hintText: 'پیامت را بنویس...',
                        filled: true,
                        fillColor: const Color(0xFF202127),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(25),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding:
                            const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 13,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: loading ? null : sendMessage,
                    icon: const Icon(Icons.arrow_upward),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFF9875E8),
                      foregroundColor: Colors.white,
                    ),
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
