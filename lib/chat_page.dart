import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:uuid/uuid.dart';

import 'models/user_memory.dart';
import 'services/memory_service.dart';
import 'services/storage_service.dart';
import 'widgets/message_bubble.dart';
import 'widgets/service_card.dart';
import 'widgets/typing_indicator.dart';

// Future GPS support:
// import 'package:geolocator/geolocator.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _storageService = StorageService();
  final _memoryService = MemoryService();
  final controller = TextEditingController();
  final scrollController = ScrollController();
  final speech = SpeechToText();
  final picker = ImagePicker();

  final String webhookUrl =
      'https://hook.eu1.make.com/scmnfgpddnq2cud1vfligm5h0n3fpklr';

  late String conversationId;
  bool isListening = false;
  bool annaTyping = false;
  bool qualifyingService = false;
  bool collectingLead = false;
  String selectedService = '';
  String currentQualificationStep = '';
  String currentLeadStep = '';
  final Map<String, dynamic> leadData = {};
  XFile? selectedImageXFile;
  Uint8List? selectedImageBytes;
  int _chatGeneration = 0;
  bool _initialized = false;

  final List<Map<String, dynamic>> messages = [
    {
      'text': "👋 Welcome!\n\nI'm Anna, your AI Concierge.\n\nHow can I help you today?",
      'isUser': false,
      'time': '',
    },
  ];

  static const Map<String, List<String>> _options = {
    'Doctor': [
      'General Practitioner',
      'Medical Specialist',
      'Doctor Appointment',
      'Hospital Information',
      'Urgent Medical Assistance',
    ],
    'Pharmacy': [
      'Medication Information',
      'Prescription Assistance',
      'Find Pharmacy',
      'Night Pharmacy',
      'Other Pharmacy Question',
    ],
    'Heating': [
      'Heating Not Working',
      'No Hot Water',
      'Boiler Error',
      'Radiator Problem',
      'Heating Maintenance',
    ],
    'Plumbing': [
      'Water Leak',
      'Toilet Problem',
      'Sink or Tap Problem',
      'Blocked Drain',
      'Other Plumbing Issue',
    ],
    'Electrical': [
      'Lighting Problem',
      'Socket Problem',
      'Power Failure',
      'Electrical Installation',
      'Dangerous Electrical Situation',
    ],
    'Gardening': [
      'Lawn Mowing',
      'Tree Trimming',
      'Hedge Cutting',
      'Garden Maintenance',
      'Landscaping',
    ],
    'Auto': [
      'Car Repair',
      'Tire Replacement',
      'Battery Problem',
      'Brake Inspection',
      'Vehicle Breakdown',
    ],
    'Locksmith': [
      'Locked Out',
      'Lost Keys',
      'Broken Lock',
      'Lock Replacement',
      'Urgent Locksmith Assistance',
    ],
  };

  static const Map<String, List<String>> _keywords = {
    'Doctor': ['doctor', 'hospital', 'clinic', 'medical', 'physician'],
    'Pharmacy': ['pharmacy', 'medicine', 'medication', 'prescription'],
    'Heating': ['heating', 'boiler', 'radiator', 'heater', 'hot water'],
    'Plumbing': ['plumber', 'plumbing', 'pipe', 'leak', 'sink', 'toilet'],
    'Electrical': ['electrician', 'electrical', 'socket', 'power', 'fuse'],
    'Gardening': ['garden', 'gardener', 'lawn', 'hedge', 'landscaping'],
    'Auto': ['mechanic', 'car repair', 'vehicle', 'tire', 'tyre', 'brake'],
    'Locksmith': ['locksmith', 'locked out', 'lost keys', 'door lock'],
  };

  @override
  void initState() {
    super.initState();
    conversationId = const Uuid().v4();
    initializeChat();
  }

  @override
  void dispose() {
    speech.stop();
    controller.dispose();
    scrollController.dispose();
    super.dispose();
  }

  String getCurrentTime() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  int getMemoryCount(UserMemory memory) => [
    memory.name,
    memory.vehicle,
    memory.city,
    memory.phone,
  ].where((value) => value != null && value.trim().isNotEmpty).length;

  Future<void> initializeChat() async {
    try {
      final savedId = await _storageService.loadConversationId();
      final loaded = await _storageService.loadMessages();
      if (!mounted) return;
      conversationId = savedId ?? conversationId;
      if (savedId == null) {
        await _storageService.saveConversationId(conversationId);
      }
      if (!mounted) return;
      setState(() {
        if (loaded.isNotEmpty) {
          messages
            ..clear()
            ..addAll(loaded);
        }
        _initialized = true;
      });
    } catch (e) {
      debugPrint('Chat initialization failed: $e');
      if (mounted) setState(() => _initialized = true);
    }
  }

  Future<void> _save() => _storageService.saveMessages(messages);

  Future<void> addAnnaMessage(String text) async {
    if (!mounted) return;
    setState(
      () => messages.add({
        'text': text,
        'isUser': false,
        'time': getCurrentTime(),
      }),
    );
    await _save();
    scrollToBottom();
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

  Future<void> clearChat() async {
    _chatGeneration++;
    if (isListening) await speech.stop();
    if (!mounted) return;
    setState(() {
      messages
        ..clear()
        ..add({
          'text': "👋 Welcome!\n\nI'm Anna, your AI Concierge.\n\nHow can I help you today?",
          'isUser': false,
          'time': getCurrentTime(),
        });
      annaTyping = false;
      isListening = false;
      selectedImageXFile = null;
      selectedImageBytes = null;
      qualifyingService = false;
      selectedService = '';
      currentQualificationStep = '';
      collectingLead = false;
      currentLeadStep = '';
      leadData.clear();
      controller.clear();
    });
    await _save();
    scrollToBottom();
  }

  Future<void> updateMemory(String message) async {
    final memory = await _memoryService.loadMemory();
    final lower = message.toLowerCase();
    String? after(String marker) {
      final index = lower.indexOf(marker);
      if (index < 0) return null;
      final value = message.substring(index + marker.length).trim();
      return value.isEmpty ? null : value;
    }

    memory.name = after('my name is') ?? memory.name;
    memory.city = after('i live in') ?? memory.city;
    memory.vehicle = after('i drive') ?? memory.vehicle;
    memory.phone = after('my phone number is') ?? memory.phone;
    await _memoryService.saveMemory(memory);
  }

  String? _detectService(String text) {
    final lower = text.toLowerCase();
    for (final entry in _keywords.entries) {
      if (entry.value.any((word) => lower.contains(word))) return entry.key;
    }
    return null;
  }

  Future<void> startServiceQualification(String service) async {
    if (!_initialized || qualifyingService || collectingLead || annaTyping)
      return;
    final options = _options[service];
    if (options == null) return;
    setState(() {
      qualifyingService = true;
      selectedService = service;
      currentQualificationStep = 'service_type';
      leadData
        ..clear()
        ..['service'] = service;
      controller.clear();
    });
    final lines = <String>[
      'I can help with $service. What kind of assistance do you need?',
      '',
      for (var i = 0; i < options.length; i++) '${i + 1}. ${options[i]}',
    ];
    await addAnnaMessage(lines.join('\n'));
  }

  Future<void> processServiceQualification(String answer) async {
    final value = answer.trim();
    switch (currentQualificationStep) {
      case 'service_type':
        final options = _options[selectedService]!;
        final index = int.tryParse(value);
        String choice;
        if (index != null && index >= 1 && index <= options.length) {
          choice = options[index - 1];
        } else {
          final matches = options.where(
            (o) => o.toLowerCase() == value.toLowerCase(),
          );
          if (matches.isEmpty) {
            await addAnnaMessage(
              'Please choose a number from 1 to ${options.length}.',
            );
            return;
          }
          choice = matches.first;
        }
        leadData['service_type'] = choice;
        if (selectedService == 'Doctor' &&
            choice == 'Urgent Medical Assistance') {
          qualifyingService = false;
          currentQualificationStep = '';
          await addAnnaMessage(
            '🚨 In Germany, call 112 for a life-threatening emergency. For urgent non-life-threatening medical care, call 116117. Do not wait for a booking.',
          );
          return;
        }
        if (selectedService == 'Electrical' &&
            choice == 'Dangerous Electrical Situation') {
          qualifyingService = false;
          currentQualificationStep = '';
          await addAnnaMessage(
            '⚠️ Keep away from exposed wiring or sparks. Do not touch the equipment. If there is fire or immediate danger in Germany, call 112.',
          );
          return;
        }
        currentQualificationStep = 'city';
        await addAnnaMessage('Which city do you need this service in?');
        break;
      case 'city':
        leadData['city'] = value;
        currentQualificationStep = 'action';
        await addAnnaMessage(
          'What would you like to do next?\n\n1. Get information\n2. Request an appointment\n3. Request a callback',
        );
        break;
      case 'action':
        if (value == '1') {
          qualifyingService = false;
          currentQualificationStep = '';
          await addAnnaMessage('Please describe your question in more detail.');
        } else if (value == '2' || value == '3') {
          leadData['request_type'] = value == '2' ? 'Appointment' : 'Callback';
          final details = Map<String, dynamic>.from(leadData);
          qualifyingService = false;
          currentQualificationStep = '';
          await startLeadFlow(selectedService, initialData: details);
        } else {
          await addAnnaMessage('Please choose 1, 2 or 3.');
        }
        break;
    }
  }

  Future<void> startLeadFlow(
    String service, {
    Map<String, dynamic>? initialData,
  }) async {
    leadData
      ..clear()
      ..addAll(initialData ?? {})
      ..['service'] = service;
    collectingLead = true;
    currentLeadStep = 'name';
    await addAnnaMessage(
      'I can help with your $service request. What is your name?',
    );
  }

  Future<bool> submitLead() async {
    try {
      final response = await http
          .post(
            Uri.parse(webhookUrl),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'type': 'lead',
              'conversation_id': conversationId,
              'message': 'New ${leadData['service']} service request',
              ...leadData,
            }),
          )
          .timeout(const Duration(seconds: 20));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      debugPrint('Lead submission failed: $e');
      return false;
    }
  }

  Future<void> processLeadFlow(String answer) async {
    final memory = await _memoryService.loadMemory();
    switch (currentLeadStep) {
      case 'name':
        leadData['name'] = answer;
        memory.name = answer;
        await _memoryService.saveMemory(memory);
        currentLeadStep = 'phone';
        await addAnnaMessage('What phone number should we contact you on?');
        break;
      case 'phone':
        leadData['phone'] = answer;
        memory.phone = answer;
        await _memoryService.saveMemory(memory);
        currentLeadStep = 'city';
        await addAnnaMessage('Which city are you located in?');
        break;
      case 'city':
        leadData['city'] = answer;
        memory.city = answer;
        await _memoryService.saveMemory(memory);
        currentLeadStep = 'date';
        await addAnnaMessage('What is your preferred appointment date?');
        break;
      case 'date':
        leadData['appointment_date'] = answer;
        final generation = _chatGeneration;
        final success = await submitLead();
        if (!mounted || generation != _chatGeneration) return;
        if (success) {
          collectingLead = false;
          currentLeadStep = '';
          await addAnnaMessage(
            '✅ Your request was accepted by the service. We will contact you soon.',
          );
        } else {
          await addAnnaMessage(
            '⚠️ I could not submit your request. Your details remain in this session. Enter the date again to retry.',
          );
        }
        break;
    }
  }

  Future<void> startListening() async {
    try {
      final available = await speech.initialize(
        onStatus: (status) {
          if (mounted && (status == 'done' || status == 'notListening')) {
            setState(() => isListening = false);
          }
        },
      );
      if (!available || !mounted) return;
      setState(() => isListening = true);
      await speech.listen(
        onResult: (result) {
          if (!mounted) return;
          controller.text = result.recognizedWords;
          controller.selection = TextSelection.collapsed(
            offset: controller.text.length,
          );
        },
      );
    } catch (e) {
      debugPrint('Speech recognition error: $e');
      if (mounted) setState(() => isListening = false);
    }
  }

  Future<void> stopListening() async {
    await speech.stop();
    if (mounted) setState(() => isListening = false);
  }

  Future<void> _chooseImage(ImageSource source) async {
    try {
      final image = await picker.pickImage(source: source, imageQuality: 80);
      if (image == null) return;
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      setState(() {
        selectedImageXFile = image;
        selectedImageBytes = bytes;
      });
    } catch (e) {
      debugPrint('Image selection error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to select image.')),
        );
      }
    }
  }

  Future<void> pickImage() => _chooseImage(ImageSource.gallery);
  Future<void> takePhoto() => _chooseImage(ImageSource.camera);

  Future<void> showImagePicker() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('Take Photo'),
              onTap: () {
                Navigator.pop(sheetContext);
                takePhoto();
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose From Gallery'),
              onTap: () {
                Navigator.pop(sheetContext);
                pickImage();
              },
            ),
          ],
        ),
      ),
    );
  }

  String _replyFrom(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException('Server returned ${response.statusCode}');
    }
    if (response.body.trim().isEmpty) return 'No reply received.';
    try {
      final data = jsonDecode(response.body);
      if (data is Map && data['reply'] != null) return data['reply'].toString();
    } catch (_) {
      // Plain text is also a valid response.
    }
    return response.body;
  }

  Future<String> _sendToBackend(String message, String memoryContext) async {
    if (selectedImageXFile != null && selectedImageBytes != null) {
      final request = http.MultipartRequest('POST', Uri.parse(webhookUrl));
      request.fields.addAll({
        'type': 'image',
        'message': message,
        'conversation_id': conversationId,
        'has_image': 'true',
      });
      request.files.add(
        http.MultipartFile.fromBytes(
          'image',
          selectedImageBytes!,
          filename: selectedImageXFile!.name,
        ),
      );
      final streamed = await request.send().timeout(
        const Duration(seconds: 30),
      );
      return _replyFrom(await http.Response.fromStream(streamed));
    }
    final body = jsonEncode({
      'type': 'chat',
      'message': '$memoryContext\n\nUser: $message',
      'conversation_id': conversationId,
      'has_image': false,
    });
    for (var attempt = 1; attempt <= 3; attempt++) {
      try {
        final response = await http
            .post(
              Uri.parse(webhookUrl),
              headers: {'Content-Type': 'application/json'},
              body: body,
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 429 || response.statusCode >= 500) {
          if (attempt < 3) {
            await Future.delayed(Duration(seconds: attempt));
            continue;
          }
        }
        return _replyFrom(response);
      } on TimeoutException {
        if (attempt == 3) rethrow;
        await Future.delayed(Duration(seconds: attempt));
      } on http.ClientException {
        if (attempt == 3) rethrow;
        await Future.delayed(Duration(seconds: attempt));
      }
    }
    throw StateError('Request failed');
  }

  Future<void> sendQuickMessage(String text) async {
    if (!_initialized || annaTyping || qualifyingService || collectingLead)
      return;
    controller.text = text;
    await sendMessage();
  }

  Future<void> sendMessage() async {
    if (!_initialized || annaTyping) return;
    final userText = controller.text.trim();
    if (userText.isEmpty && selectedImageBytes == null) return;
    final generation = _chatGeneration;
    controller.clear();

    if (userText.isNotEmpty && !qualifyingService && !collectingLead) {
      await updateMemory(userText);
    }
    if (!mounted || generation != _chatGeneration) return;
    final memory = await _memoryService.loadMemory();
    if (!mounted || generation != _chatGeneration) return;

    setState(() {
      messages.add({
        'text': userText.isEmpty ? '📷 Photo attached' : userText,
        'isUser': true,
        'time': getCurrentTime(),
      });
    });
    await _save();
    if (!mounted || generation != _chatGeneration) return;
    scrollToBottom();

    if (qualifyingService) {
      await processServiceQualification(userText);
      return;
    }
    if (collectingLead) {
      await processLeadFlow(userText);
      return;
    }

    final lower = userText.toLowerCase().trim();
    if (lower == 'who am i' ||
        lower == 'who am i?' ||
        lower.contains('what do you know about me') ||
        lower.contains('what do you remember about me')) {
      final facts = <String>[
        if (memory.name?.isNotEmpty == true) '👤 Name: ${memory.name}',
        if (memory.city?.isNotEmpty == true) '📍 City: ${memory.city}',
        if (memory.vehicle?.isNotEmpty == true) '🚗 Vehicle: ${memory.vehicle}',
        if (memory.phone?.isNotEmpty == true) '📞 Phone: ${memory.phone}',
      ];
      await addAnnaMessage(
        facts.isEmpty ? "I don't know much about you yet." : facts.join('\n'),
      );
      return;
    }

    // An attached image takes priority over keyword-based service detection.
    if (selectedImageBytes == null) {
      final service = _detectService(lower);
      if (service != null) {
        await startServiceQualification(service);
        return;
      }
    }

    setState(() => annaTyping = true);
    final memoryContext =
        '''User Information:
Name: ${memory.name ?? 'Unknown'}
Vehicle: ${memory.vehicle ?? 'Unknown'}
City: ${memory.city ?? 'Unknown'}
Phone: ${memory.phone ?? 'Unknown'}
Use this information naturally during the conversation.''';
    try {
      final reply = await _sendToBackend(userText, memoryContext);
      if (!mounted || generation != _chatGeneration) return;
      setState(() {
        annaTyping = false;
        selectedImageXFile = null;
        selectedImageBytes = null;
        messages.add({
          'text': reply,
          'isUser': false,
          'time': getCurrentTime(),
        });
      });
    } on TimeoutException {
      if (!mounted || generation != _chatGeneration) return;
      setState(() {
        annaTyping = false;
        messages.add({
          'text': '⏱️ Anna is taking longer than expected. Please try again.',
          'isUser': false,
          'time': getCurrentTime(),
        });
      });
    } catch (e) {
      debugPrint('Chat request failed: $e');
      if (!mounted || generation != _chatGeneration) return;
      setState(() {
        annaTyping = false;
        messages.add({
          'text': '⚠️ Unable to contact Anna right now. Please check your connection and try again.',
          'isUser': false,
          'time': getCurrentTime(),
        });
      });
    }
    await _save();
    scrollToBottom();
  }

  Future<bool> _confirm(String title, String description) async {
    return await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(title),
            content: Text(description),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Clear'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _showMemory() async {
    final memory = await _memoryService.loadMemory();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Anna Memory (${getMemoryCount(memory)} facts)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('Name'),
              subtitle: Text(memory.name ?? 'Unknown'),
            ),
            ListTile(
              title: const Text('Vehicle'),
              subtitle: Text(memory.vehicle ?? 'Unknown'),
            ),
            ListTile(
              title: const Text('City'),
              subtitle: Text(memory.city ?? 'Unknown'),
            ),
            ListTile(
              title: const Text('Phone'),
              subtitle: Text(memory.phone ?? 'Unknown'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _clearMemoryConfirmed() async {
    if (!await _confirm(
      'Clear Anna Memory?',
      'Anna will forget saved name, phone, city and vehicle. Chat history will remain.',
    ))
      return;
    try {
      await _memoryService.clearMemory();
      if (!mounted) return;
      setState(() {
        collectingLead = false;
        qualifyingService = false;
        currentLeadStep = '';
        currentQualificationStep = '';
        selectedService = '';
        leadData.clear();
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Anna memory cleared.')));
    } catch (e) {
      debugPrint('Memory clearing failed: $e');
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Unable to clear memory.')),
        );
    }
  }

  Widget _card(String title, String service) => ServiceCard(
    title: title,
    onTap: () => startServiceQualification(service),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: const Color(0xFF2563EB),
        foregroundColor: Colors.white,
        title: const Text('Anna AI Concierge'),
        actions: [
          IconButton(
            tooltip: 'View Memory',
            icon: const Icon(Icons.psychology),
            onPressed: _showMemory,
          ),
          IconButton(
            tooltip: 'Clear Chat',
            icon: const Icon(Icons.delete_sweep),
            onPressed: () async {
              if (!await _confirm(
                'Clear Chat?',
                'Delete chat messages but keep Anna memory?',
              ))
                return;
              await clearChat();
              if (mounted)
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Chat history cleared.')),
                );
            },
          ),
          IconButton(
            tooltip: 'Clear Memory',
            icon: const Icon(Icons.delete_forever),
            onPressed: _clearMemoryConfirmed,
          ),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 96,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  _card('🏥 Doctor', 'Doctor'),
                  _card('💊 Pharmacy', 'Pharmacy'),
                  _card('🔥 Heating', 'Heating'),
                  _card('🚿 Plumbing', 'Plumbing'),
                  _card('⚡ Electrical', 'Electrical'),
                  _card('🌿 Gardening', 'Gardening'),
                  _card('🚗 Auto', 'Auto'),
                  _card('🔑 Locksmith', 'Locksmith'),
                ],
              ),
            ),
          ),
          if (selectedImageBytes != null)
            SizedBox(
              height: 160,
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Image.memory(
                        selectedImageBytes!,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove Image',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() {
                      selectedImageXFile = null;
                      selectedImageBytes = null;
                    }),
                  ),
                ],
              ),
            ),
          if (isListening)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('🎤 Listening...'),
            ),
          Expanded(
            child: ListView.builder(
              controller: scrollController,
              padding: const EdgeInsets.all(12),
              itemCount: messages.length + (annaTyping ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == messages.length) return const TypingIndicator();
                return MessageBubble(msg: messages[index]);
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Attach Image',
                    icon: const Icon(Icons.add_photo_alternate),
                    onPressed: annaTyping ? null : showImagePicker,
                  ),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 4,
                      onSubmitted: (_) => sendMessage(),
                      decoration: const InputDecoration(
                        hintText: 'Describe your issue...',
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: isListening ? 'Stop Listening' : 'Voice Input',
                    icon: Icon(isListening ? Icons.mic_off : Icons.mic),
                    onPressed: annaTyping
                        ? null
                        : () {
                            if (isListening) {
                              stopListening();
                            } else {
                              startListening();
                            }
                          },
                  ),
                  IconButton(
                    tooltip: 'Send',
                    icon: const Icon(Icons.send),
                    onPressed: annaTyping || !_initialized ? null : sendMessage,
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
