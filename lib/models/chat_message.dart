import 'package:rumble/src/rust/api/client.dart';

class ChatMessage {
  final String senderName;
  final String content;
  final DateTime timestamp;
  final bool isSelf;
  final bool isSystem;

  /// Sent to people, not to a channel, so the channel did not see it.
  final bool isPrivate;
  final MumbleUser? sender;

  /// Who got a private message from you
  final String? recipientName;

  ChatMessage({
    required this.senderName,
    required this.content,
    required this.timestamp,
    required this.isSelf,
    this.isSystem = false,
    this.isPrivate = false,
    this.sender,
    this.recipientName,
  });
}
