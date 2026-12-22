import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:provider/provider.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:rumble/src/rust/api/client.dart';
import 'package:rumble/utils/html_utils.dart';
import 'package:rumble/utils/initials.dart';
import 'package:rumble/utils/layout_constants.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/components/rumble_tooltip.dart';
import 'package:rumble/components/change_username_dialog.dart';
import 'package:rumble/components/settings/settings_dialog.dart';
import 'package:rumble/components/hotkey_recorder.dart';
import 'package:rumble/models/hotkey_action.dart';

class ChannelTree extends StatefulWidget {
  final List<MumbleChannel> channels;
  final List<MumbleUser> users;
  final Map<int, bool> talkingUsers;
  final MumbleUser? self;
  final bool hasMicPermission;
  final Function(MumbleChannel) onChannelTap;
  // Without it there is no "Change Username" in the own menu
  final ValueChanged<String>? onChangeUsername;
  // Without it there is no "Send Private Message" in the menu of others
  final ValueChanged<MumbleUser>? onPrivateMessage;

  const ChannelTree({
    super.key,
    required this.channels,
    required this.users,
    required this.talkingUsers,
    this.self,
    required this.hasMicPermission,
    required this.onChannelTap,
    this.onChangeUsername,
    this.onPrivateMessage,
  });

  @override
  State<ChannelTree> createState() => _ChannelTreeState();
}

class _ChannelTreeState extends State<ChannelTree> {
  final Set<int> _manualToggles = {};

  // Selection state
  int? _selectedChannelId;
  int? _selectedUserSession;

  // Hover state
  int? _hoveredChannelId;
  int? _hoveredUserSession;

  // Track flattened list of visible items for keyboard navigation
  final List<dynamic> _visibleItems = [];

  // Which saved server the channels belong to
  String get _serverId =>
      Provider.of<MumbleService>(context, listen: false).currentServer?.id ??
      '';

  Set<int> _getVisibleChannelIds(bool hideEmpty) {
    if (!hideEmpty) return widget.channels.map((c) => c.id).toSet();

    final result = <int>{0}; // Root always visible

    void addPath(int? channelId) {
      int? currentId = channelId;
      while (currentId != null && !result.contains(currentId)) {
        result.add(currentId);
        final current = widget.channels.cast<MumbleChannel?>().firstWhere(
          (c) => c?.id == currentId,
          orElse: () => null,
        );
        currentId = current?.parentId;
      }
    }

    for (final user in widget.users) {
      addPath(user.channelId);
    }

    if (widget.self != null) {
      addPath(widget.self!.channelId);
    }

    // Channels kept in view by choice, such as an AFK channel
    final known = widget.channels.map((c) => c.id).toSet();
    final settings = Provider.of<SettingsService>(context, listen: false);
    for (final id in settings.alwaysShownChannels(_serverId)) {
      if (known.contains(id)) addPath(id);
    }

    return result;
  }

  Set<int> get _channelsWithUsers => _getVisibleChannelIds(true);

  bool _isExpanded(int channelId) {
    if (_channelsWithUsers.contains(channelId)) return true;
    return _manualToggles.contains(channelId);
  }

  void _toggleChannel(int channelId) {
    setState(() {
      if (_manualToggles.contains(channelId)) {
        _manualToggles.remove(channelId);
      } else {
        _manualToggles.add(channelId);
      }
    });
  }

  void _onEnterChannel(MumbleChannel channel) {
    widget.onChannelTap(channel);
  }

  void _selectChannel(MumbleChannel channel) {
    setState(() {
      _selectedChannelId = channel.id;
      _selectedUserSession = null;
    });
  }

  void _selectUser(MumbleUser user) {
    setState(() {
      _selectedUserSession = user.session;
      _selectedChannelId = null;
    });
  }

  void _showChangeUsernameDialog(BuildContext context, MumbleUser self) {
    final mumbleService = Provider.of<MumbleService>(context, listen: false);
    final onChange = widget.onChangeUsername!;

    showShadDialog(
      context: context,
      builder: (context) => ChangeUsernameDialog(
        currentName: self.name,
        isRegistered: self.isRegistered,
        waitLeft: () => mumbleService.renameWaitLeft,
        onChange: onChange,
      ),
    );
  }

  void _showSetNoticeDialog(BuildContext context, MumbleUser self) {
    final initialText = self.comment ?? '';
    final controller = TextEditingController(text: initialText);
    if (initialText.isNotEmpty) {
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: initialText.length,
      );
    }

    showShadDialog(
      context: context,
      builder: (context) => ShadDialog(
        title: const Text('Set Personal Notice'),
        description: const Text('This notice will be visible to other users.'),
        actions: [
          ShadButton.outline(
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(context).pop(),
          ),
          ShadButton(
            child: const Text('Save Notice'),
            onPressed: () {
              Provider.of<MumbleService>(
                context,
                listen: false,
              ).setComment(controller.text);
              Navigator.of(context).pop();
            },
          ),
        ],
        child: Container(
          width: 400,
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: ShadInput(
            controller: controller,
            placeholder: const Text('Enter your notice...'),
            maxLines: 3,
            autofocus: true,
          ),
        ),
      ),
    );
  }

  void _showUserVolumeDialog(BuildContext context, MumbleUser user) {
    final mumbleService = Provider.of<MumbleService>(context, listen: false);
    double volume = mumbleService.getUserVolume(user);

    showShadDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          final theme = ShadTheme.of(context);
          return ShadDialog(
            title: Text('Volume for ${user.name}'),
            description: const Text(
              'Adjust the playback volume for this user individually.',
            ),
            actions: [
              ShadButton(
                child: const Text('Close'),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
            child: Container(
              width: 400,
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Row(
                children: [
                  Expanded(
                    child: ShadSlider(
                      initialValue: volume,
                      min: 0.0,
                      max: 2.0,
                      onChanged: (v) {
                        setState(() => volume = v);
                        mumbleService.setUserVolume(user, v);
                      },
                    ),
                  ),
                  const SizedBox(width: 16),
                  Text(
                    '${(volume * 100).round()}%',
                    style: theme.textTheme.muted,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _changeAvatar(BuildContext context) async {
    final mumbleService = Provider.of<MumbleService>(context, listen: false);

    final result = await FilePicker.pickFiles(
      type: FileType.image,
    );

    if (result.isNotEmpty && result.single.path != null) {
      try {
        final file = File(result.single.path!);
        final bytes = await file.readAsBytes();

        final image = img.decodeImage(bytes);
        if (image == null) {
          if (context.mounted) {
            ShadToaster.of(context).show(
              const ShadToast(
                title: Text('Error'),
                description: Text('Could not decode the image.'),
              ),
            );
          }
          return;
        }

        final resized = img.copyResize(image, width: 320, height: 320);
        final encoded = img.encodePng(resized);

        mumbleService.setAvatar(Uint8List.fromList(encoded));
      } catch (e) {
        if (context.mounted) {
          ShadToaster.of(context).show(
            ShadToast(
              title: const Text('Error'),
              description: Text('Failed to set avatar: $e'),
            ),
          );
        }
      }
    }
  }

  void _clearAvatar(BuildContext context) {
    Provider.of<MumbleService>(context, listen: false).setAvatar(null);
  }

  void _showSettings(BuildContext context, {String? tab}) {
    final settings = Provider.of<SettingsService>(context, listen: false);
    final mumbleService = Provider.of<MumbleService>(context, listen: false);

    showShadDialog(
      context: context,
      builder: (context) => SettingsDialog(
        settings: settings,
        mumbleService: mumbleService,
        initialTab: tab,
        onShowHotkeyRecorder: (context, settings, {action}) {
          showShadDialog(
            context: context,
            builder: (context) => HotkeyRecorder(
              settings: settings,
              action: action ?? HotkeyAction.pushToTalk,
            ),
          );
        },
      ),
    );
  }

  ShadContextMenuItem _buildUserContextMenuItem(
    BuildContext context, {
    required VoidCallback onPressed,
    required Widget leading,
    required String label,
    required String tooltip,
    bool showLearnMore = false,
  }) {
    final theme = ShadTheme.of(context);
    return ShadContextMenuItem(
      onPressed: onPressed,
      leading: leading,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showLearnMore)
            ShadButton.link(
              onPressed: () {
                _showSettings(context, tab: 'certificates');
              },
              padding: const EdgeInsets.only(right: 8),
              child: const Text('Learn more'),
            ),
          RumbleTooltip(
            message: tooltip,
            child: Icon(
              LucideIcons.info,
              size: 14,
              color: theme.colorScheme.mutedForeground.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsService>(context);
    final visibleChannelIds = _getVisibleChannelIds(settings.hideEmptyChannels);

    _visibleItems.clear();
    final rootChannels = widget.channels
        .where(
          (c) =>
              (c.parentId == null || c.id == 0) &&
              visibleChannelIds.contains(c.id),
        )
        .toList();

    // Sort root channels
    rootChannels.sort((a, b) => a.position.compareTo(b.position));

    _buildVisibleItems(rootChannels, visibleChannelIds);

    return Shortcuts(
      shortcuts: {
        LogicalKeySet(LogicalKeyboardKey.arrowUp): const _ArrowIntent.up(),
        LogicalKeySet(LogicalKeyboardKey.arrowDown): const _ArrowIntent.down(),
        LogicalKeySet(LogicalKeyboardKey.arrowLeft): const _ArrowIntent.left(),
        LogicalKeySet(LogicalKeyboardKey.arrowRight):
            const _ArrowIntent.right(),
        LogicalKeySet(LogicalKeyboardKey.enter): const _EnterIntent(),
      },
      child: Actions(
        actions: {
          _ArrowIntent: CallbackAction<_ArrowIntent>(
            onInvoke: (intent) => _handleNavigation(intent.direction),
          ),
          _EnterIntent: CallbackAction<_EnterIntent>(
            onInvoke: (intent) {
              if (_selectedChannelId != null) {
                final channel = widget.channels.firstWhere(
                  (c) => c.id == _selectedChannelId,
                );
                _onEnterChannel(channel);
              }
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Align(
            alignment: Alignment.topCenter,
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: rootChannels
                    .map(
                      (c) =>
                          _buildChannelItem(context, c, 0, visibleChannelIds),
                    )
                    .toList(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _buildVisibleItems(
    List<MumbleChannel> currentChannels,
    Set<int> visibleChannelIds,
  ) {
    for (var channel in currentChannels) {
      _visibleItems.add(channel);
      if (_isExpanded(channel.id)) {
        // Add users
        final usersInChannel = widget.users
            .where((u) => u.channelId == channel.id)
            .toList();

        // Sort users by name
        usersInChannel.sort(
          (a, b) => (a.name).toLowerCase().compareTo((b.name).toLowerCase()),
        );

        for (var user in usersInChannel) {
          _visibleItems.add(user);
        }

        // Add subchannels
        final subChannels = widget.channels
            .where(
              (c) =>
                  c.parentId == channel.id && visibleChannelIds.contains(c.id),
            )
            .toList();

        // Sort subchannels
        subChannels.sort((a, b) {
          if (a.position != b.position) {
            return (a.position).compareTo(b.position);
          }
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });

        _buildVisibleItems(subChannels, visibleChannelIds);
      }
    }
  }

  void _handleNavigation(TraversalDirection direction) {
    if (_visibleItems.isEmpty) return;

    int currentIndex = -1;
    if (_selectedChannelId != null) {
      currentIndex = _visibleItems.indexWhere(
        (item) => item is MumbleChannel && item.id == _selectedChannelId,
      );
    } else if (_selectedUserSession != null) {
      currentIndex = _visibleItems.indexWhere(
        (item) => item is MumbleUser && item.session == _selectedUserSession,
      );
    }

    if (direction == TraversalDirection.down) {
      currentIndex = (currentIndex + 1).clamp(0, _visibleItems.length - 1);
    } else if (direction == TraversalDirection.up) {
      currentIndex = (currentIndex - 1).clamp(0, _visibleItems.length - 1);
    } else if (direction == TraversalDirection.right) {
      if (_selectedChannelId != null) {
        if (!_isExpanded(_selectedChannelId!)) {
          _toggleChannel(_selectedChannelId!);
        }
      }
      return;
    } else if (direction == TraversalDirection.left) {
      if (_selectedChannelId != null) {
        if (_isExpanded(_selectedChannelId!)) {
          _toggleChannel(_selectedChannelId!);
        } else {
          final channel = widget.channels.firstWhere(
            (c) => c.id == _selectedChannelId,
          );
          if (channel.parentId != null) {
            final parent = widget.channels.firstWhere(
              (c) => c.id == channel.parentId,
            );
            _selectChannel(parent);
          }
        }
      } else if (_selectedUserSession != null) {
        final user = widget.users.firstWhere(
          (u) => u.session == _selectedUserSession,
          orElse: () => widget.self!,
        );
        final channel = widget.channels.firstWhere(
          (c) => c.id == user.channelId,
        );
        _selectChannel(channel);
      }
      return;
    }

    if (currentIndex != -1) {
      final item = _visibleItems[currentIndex];
      if (item is MumbleChannel) {
        _selectChannel(item);
      } else if (item is MumbleUser) {
        _selectUser(item);
      }
    }
  }

  // The space above and below the button counts as part of it: 44 px to hit
  Widget _buildJoinButton(MumbleChannel channel) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _onEnterChannel(channel),
      child: SizedBox(
        height: 44,
        child: Center(
          widthFactor: 1,
          child: ShadButton(
            key: ValueKey('join-${channel.id}'),
            size: ShadButtonSize.sm,
            height: 34,
            onPressed: () => _onEnterChannel(channel),
            child: const Text('Join'),
          ),
        ),
      ),
    );
  }

  Widget _buildChannelItem(
    BuildContext context,
    MumbleChannel channel,
    int depth,
    Set<int> visibleChannelIds,
  ) {
    final theme = ShadTheme.of(context);
    final subChannels = widget.channels
        .where(
          (c) => c.parentId == channel.id && visibleChannelIds.contains(c.id),
        )
        .toList();
    final usersInChannel = widget.users
        .where((u) => u.channelId == channel.id)
        .toList();

    subChannels.sort((a, b) {
      if (a.position != b.position) {
        return (a.position).compareTo(b.position);
      }
      return (a.name).toLowerCase().compareTo((b.name).toLowerCase());
    });

    usersInChannel.sort(
      (a, b) => (a.name).toLowerCase().compareTo((b.name).toLowerCase()),
    );

    int userCount = usersInChannel.length;
    final bool isRoot = channel.id == 0;
    final bool isMyChannel = widget.self?.channelId == channel.id;
    final bool expanded = _isExpanded(channel.id);
    final bool hasChildren =
        subChannels.isNotEmpty || usersInChannel.isNotEmpty;
    final bool isSelected = _selectedChannelId == channel.id;
    final bool isHovered = _hoveredChannelId == channel.id;

    // A finger cannot double-click comfortably, so phones and narrow windows
    // get a Join button on the selected channel instead
    final bool isTouch =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final bool tapToJoin = isTouch || LayoutConstants.isSlim(context);
    final bool showJoin = tapToJoin && isSelected && !isMyChannel;

    final row = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hoveredChannelId = channel.id),
      onExit: (_) => setState(() => _hoveredChannelId = null),
      child: Container(
        margin: const EdgeInsets.only(left: 4, right: 12, top: 1, bottom: 1),
        // Fixed on phones, so nothing moves when the button appears
        constraints: tapToJoin ? const BoxConstraints(minHeight: 44) : null,
        padding: EdgeInsets.symmetric(
          horizontal: 8,
          vertical: tapToJoin ? 0 : 6,
        ),
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary.withValues(alpha: 0.1)
              : isHovered
              ? theme.colorScheme.primary.withValues(alpha: 0.05)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            SizedBox(width: depth * 16.0),
            GestureDetector(
              onTap: () => _toggleChannel(channel.id),
              child: Container(
                width: 20,
                height: 20,
                alignment: Alignment.center,
                child: hasChildren && channel.id != 0
                    ? Icon(
                        expanded
                            ? LucideIcons.chevronDown
                            : LucideIcons.chevronRight,
                        size: 14,
                        color: theme.colorScheme.foreground.withValues(
                          alpha: 0.4,
                        ),
                      )
                    : null,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Text(
                  channel.name,
                  softWrap: false,
                  style: theme.textTheme.small.copyWith(
                    color: isMyChannel
                        ? theme.colorScheme.primary
                        : theme.textTheme.small.color,
                  ),
                ),
              ),
            ),
            if (!isRoot &&
                Provider.of<SettingsService>(context, listen: false)
                    .isChannelAlwaysShown(_serverId, channel.id)) ...[
              const SizedBox(width: 4),
              RumbleTooltip(
                message: 'Kept visible when empty',
                child: Icon(
                  LucideIcons.pin,
                  key: ValueKey('pinned-${channel.id}'),
                  size: 12,
                  color: theme.colorScheme.mutedForeground,
                ),
              ),
            ],
            if (userCount > 0 || isRoot) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: theme.colorScheme.muted.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  isRoot
                      ? '${widget.users.length}/${Provider.of<MumbleService>(context, listen: false).maxUsers ?? "?"}'
                      : '$userCount',
                  style: theme.textTheme.muted.copyWith(fontSize: 10),
                ),
              ),
              if (isRoot) ...[
                const SizedBox(width: 4),
                Consumer<SettingsService>(
                  builder: (context, settings, _) => RumbleTooltip(
                    message: settings.hideEmptyChannels
                        ? 'Show empty channels'
                        : 'Hide empty channels',
                    child: ShadIconButton.ghost(
                      width: 24,
                      height: 24,
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        settings.setHideEmptyChannels(
                          !settings.hideEmptyChannels,
                        );
                      },
                      icon: Icon(
                        settings.hideEmptyChannels
                            ? LucideIcons.eyeOff
                            : LucideIcons.eye,
                        size: 14,
                        color: settings.hideEmptyChannels
                            ? theme.colorScheme.primary
                            : theme.colorScheme.mutedForeground,
                      ),
                    ),
                  ),
                ),
              ],
            ],
            if (channel.isEnterRestricted == true) ...[
              const SizedBox(width: 4),
              RumbleTooltip(
                message: 'Restricted Access',
                child: Icon(
                  LucideIcons.lock,
                  size: 12,
                  color: theme.colorScheme.mutedForeground,
                ),
              ),
            ],
            if (channel.description != null &&
                channel.description!.isNotEmpty) ...[
              const SizedBox(width: 6),
              RumbleTooltip(
                message: 'Channel Info',
                child: NoticeButton(
                  title: 'Channel Description',
                  notice: HtmlUtils.sanitizeMumbleHtml(channel.description!),
                  icon: LucideIcons.info,
                ),
              ),
            ],
            if (showJoin) ...[
              const SizedBox(width: 8),
              _buildJoinButton(channel),
            ],
          ],
        ),
      ),
    );

    final tappable = isTouch
        // Selected by a tap, not on touch-down, so scrolling selects nothing
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _selectChannel(channel),
            child: row,
          )
        : Listener(
            onPointerDown: (_) => _selectChannel(channel),
            child: GestureDetector(
              onDoubleTap: () => _onEnterChannel(channel),
              behavior: HitTestBehavior.opaque,
              child: row,
            ),
          );

    // Held or right-clicked: keep this channel in view while it is empty. The
    // menu is outside the taps, which it would otherwise take for itself.
    final settings = Provider.of<SettingsService>(context, listen: false);
    final alwaysShown = settings.isChannelAlwaysShown(_serverId, channel.id);
    final withMenu = isRoot
        ? tappable
        : ShadContextMenuRegion(
            tapEnabled: false,
            longPressEnabled: true,
            items: [
              _buildUserContextMenuItem(
                context,
                onPressed: () => settings.setChannelAlwaysShown(
                  _serverId,
                  channel.id,
                  !alwaysShown,
                ),
                leading: Icon(
                  alwaysShown ? LucideIcons.pinOff : LucideIcons.pin,
                  size: 16,
                ),
                label: alwaysShown
                    ? 'Stop keeping visible'
                    : 'Keep visible when empty',
                tooltip:
                    'Shows this channel even when empty channels are hidden, '
                    'such as an AFK channel.',
              ),
            ],
            child: tappable,
          );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        withMenu,
        if (expanded) ...[
          ...usersInChannel.map((u) => _buildUserItem(context, u, depth)),
          ...subChannels.map(
            (c) => _buildChannelItem(context, c, depth + 1, visibleChannelIds),
          ),
        ],
      ],
    );
  }

  Widget _buildUserItem(BuildContext context, MumbleUser u, int depth) {
    final theme = ShadTheme.of(context);
    final mumbleService = Provider.of<MumbleService>(context, listen: false);
    final isTalking = widget.talkingUsers[u.session] ?? false;
    final bool isMe = widget.self?.session == u.session;
    final bool isSelected = _selectedUserSession == u.session;
    final bool isHovered = _hoveredUserSession == u.session;
    final bool isMuted = u.isMuted;
    final bool isDeaf = u.isDeafened;
    final bool isSuppressed = u.isSuppressed;
    final bool isMutedForMe =
        !isMe &&
        Provider.of<SettingsService>(
          context,
          listen: false,
        ).isUserMuted(u.name);

    Color statusColor;
    if (isTalking) {
      statusColor = Colors.blue;
    } else if (isSuppressed || isMuted || isDeaf) {
      statusColor = theme.colorScheme.destructive;
    } else {
      final bool hasMic = isMe ? widget.hasMicPermission : true;
      statusColor = hasMic ? const Color(0xFF64FFDA) : Colors.grey;
    }

    Widget content = Container(
      /**
       * Very important. Visually the user is no perfeclty aligned
       * with other channels (with their indicator point.)
       * 38 px is the standard distance and the root has a depths of 0.
       * And the next ones then + 1 * 16 , + 2 * 16 etc 
       */
      margin: EdgeInsets.only(
        left: 29.0 + ((depth) * 16.0),
        right: 16,
        top: 1,
        bottom: 1,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: isSelected
            ? theme.colorScheme.primary.withValues(alpha: 0.15)
            : isHovered
            ? theme.colorScheme.primary.withValues(alpha: 0.05)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isSelected
              ? theme.colorScheme.primary.withValues(alpha: 0.2)
              : isHovered
              ? theme.colorScheme.primary.withValues(alpha: 0.05)
              : Colors.transparent,
          width: 1,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            height: 28,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 350),
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: statusColor, width: 2),
                    boxShadow: [
                      BoxShadow(
                        color: statusColor.withValues(alpha: 0.4),
                        blurRadius: isTalking ? 8 : 4,
                        spreadRadius: isTalking ? 2 : 1,
                      ),
                    ],
                  ),
                ),
                if (u.avatar != null)
                  ZoomableAvatar(
                    avatar: u.avatar!,
                    size: 22,
                    statusColor: statusColor,
                  )
                else
                  Container(
                    key: ValueKey('initials-${u.session}'),
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: theme.colorScheme.muted,
                    ),
                    child: Text(
                      initialsOf(u.name),
                      // The circle does not grow with the system font size
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontFamily: 'Outfit',
                        fontSize: 10,
                        height: 1,
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.foreground,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                u.name,
                softWrap: false,
                style: TextStyle(
                  fontFamily: 'Outfit',
                  fontSize: 14,
                  color: (isTalking || isSelected)
                      ? theme.colorScheme.foreground
                      : theme.colorScheme.foreground.withValues(alpha: 0.6),
                  fontWeight: (isMe || isSelected)
                      ? FontWeight.w700
                      : FontWeight.w400,
                ),
              ),
            ),
          ),
          if (u.isRegistered) ...[
            const SizedBox(width: 4),
            const RumbleTooltip(
              message: 'Registered User',
              child: Icon(
                LucideIcons.shieldCheck,
                size: 14,
                color: Color(0xFFE6C681),
              ),
            ),
          ],
          if (isMe) ...[
            const SizedBox(width: 8),
            Text(
              '(You)',
              style: theme.textTheme.muted.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          if (isMuted || isSuppressed) ...[
            const SizedBox(width: 8),
            ShadButton.ghost(
              padding: EdgeInsets.zero,
              width: 20,
              height: 20,
              onPressed: () {},
              child: ShadPopover(
                controller: ShadPopoverController(),
                popover: (context) {
                  return Container(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      isSuppressed ? 'Suppressed by Server' : 'Muted',
                      style: theme.textTheme.small,
                    ),
                  );
                },
                child: Icon(
                  LucideIcons.micOff,
                  size: 14,
                  color: theme.colorScheme.destructive.withValues(alpha: 0.7),
                ),
              ),
            ),
          ],
          if (isMutedForMe) ...[
            const SizedBox(width: 6),
            RumbleTooltip(
              message: 'Muted for you',
              child: Icon(
                LucideIcons.volumeX,
                size: 14,
                color: theme.colorScheme.mutedForeground,
              ),
            ),
          ],
          if (isDeaf) ...[
            const SizedBox(width: 4),
            ShadButton.ghost(
              padding: EdgeInsets.zero,
              width: 20,
              height: 20,
              onPressed: () {},
              child: ShadPopover(
                controller: ShadPopoverController(),
                popover: (context) {
                  return Container(
                    padding: const EdgeInsets.all(12),
                    child: Text('Deafened', style: theme.textTheme.small),
                  );
                },
                child: Icon(
                  LucideIcons.headphoneOff,
                  size: 14,
                  color: theme.colorScheme.destructive.withValues(alpha: 0.7),
                ),
              ),
            ),
          ],
          if (u.comment != null && u.comment!.isNotEmpty) ...[
            const SizedBox(width: 6),
            RumbleTooltip(
              message: 'User Notice',
              child: NoticeButton(
                title: 'User Notice',
                notice: HtmlUtils.sanitizeMumbleHtml(u.comment!),
                icon: LucideIcons.fileText,
              ),
            ),
          ],
        ],
      ),
    );

    final List<Widget> contextMenuItems = [];

    if (isMe && widget.self != null) {
      if (!u.isRegistered) {
        contextMenuItems.add(
          _buildUserContextMenuItem(
            context,
            onPressed: () => _showRegisterDialog(context),
            leading: const Icon(
              LucideIcons.badgeCheck,
              size: 16,
              color: Color(0xFFE6C681),
            ),
            label: 'Register to Server',
            tooltip: 'Permanently link your identity to this name. Enables keeping avatars & notice.',
            showLearnMore: true,
          ),
        );
      }
      contextMenuItems.addAll([
        if (widget.onChangeUsername != null)
          _buildUserContextMenuItem(
            context,
            onPressed: () => _showChangeUsernameDialog(context, widget.self!),
            leading: const Icon(LucideIcons.pencil, size: 16),
            label: 'Change Username',
            tooltip: 'Pick another name for this server.',
          ),
        _buildUserContextMenuItem(
          context,
          onPressed: () => _showSetNoticeDialog(context, widget.self!),
          leading: const Icon(LucideIcons.filePenLine, size: 16),
          label: 'Set Self Notice',
          tooltip: 'Public personal message. Only permanent if registered.',
        ),
        _buildUserContextMenuItem(
          context,
          onPressed: () => _changeAvatar(context),
          leading: const Icon(LucideIcons.image, size: 16),
          label: 'Set/Change Avatar',
          tooltip: 'Upload profile picture. Only permanent if registered.',
        ),
        if (u.avatar != null)
          _buildUserContextMenuItem(
            context,
            onPressed: () => _clearAvatar(context),
            leading: const Icon(LucideIcons.imageOff, size: 16),
            label: 'Clear Avatar',
            tooltip: 'Remove current profile picture.',
          ),
        const Divider(height: 1),
        _buildUserContextMenuItem(
          context,
          onPressed: () => mumbleService.toggleMute(),
          leading: Icon(
            mumbleService.isMuted ? LucideIcons.mic : LucideIcons.micOff,
            size: 16,
          ),
          label: mumbleService.isMuted ? 'Unmute' : 'Mute',
          tooltip: 'Control whether others can hear you.',
        ),
        _buildUserContextMenuItem(
          context,
          onPressed: () => mumbleService.toggleDeafen(),
          leading: Icon(
            mumbleService.isDeafened
                ? LucideIcons.headphones
                : LucideIcons.headphoneOff,
            size: 16,
          ),
          label: mumbleService.isDeafened ? 'Undeafen' : 'Deafen',
          tooltip: 'Control whether you can hear others.',
        ),
      ]);
    }

    if (!isMe) {
      contextMenuItems.addAll([
        if (widget.onPrivateMessage case final write?)
          _buildUserContextMenuItem(
            context,
            onPressed: () => write(u),
            leading: const Icon(LucideIcons.messageSquareLock, size: 16),
            label: 'Send Private Message',
            tooltip: 'Only this person can read it.',
          ),
        _buildUserContextMenuItem(
          context,
          onPressed: () => mumbleService.setMutedForMe(u, !isMutedForMe),
          leading: Icon(
            isMutedForMe ? LucideIcons.volume2 : LucideIcons.volumeX,
            size: 16,
          ),
          label: isMutedForMe ? 'Unmute for me' : 'Mute for me',
          tooltip: 'Only you stop hearing them. They are not told.',
        ),
        _buildUserContextMenuItem(
          context,
          onPressed: () => _showUserVolumeDialog(context, u),
          leading: const Icon(LucideIcons.slidersHorizontal, size: 16),
          label: 'Adjust User Volume',
          tooltip: 'Change playback volume for this user individually.',
        ),
      ]);
    }

    if (contextMenuItems.isNotEmpty) {
      content = ShadContextMenuRegion(
        longPressEnabled: true,
        items: contextMenuItems,
        child: content,
      );
    }

    return Listener(
      onPointerDown: (_) => _selectUser(u),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hoveredUserSession = u.session),
        onExit: (_) => setState(() => _hoveredUserSession = null),
        child: content,
      ),
    );
  }

  void _showRegisterDialog(BuildContext context) {
    final theme = ShadTheme.of(context);
    final mumbleService = Provider.of<MumbleService>(context, listen: false);
    final self = mumbleService.self;
    if (self == null) return;

    showShadDialog(
      context: context,
      builder: (context) => ShadDialog(
        title: const Text('Register to Server'),
        description: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Do you want to permanently register your current name "${self.name}" on this server? '
              'This will link your current certificate with this username.',
            ),
            const SizedBox(height: 12),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () {
                  Navigator.of(context).pop();
                  _showSettings(context, tab: 'certificates');
                },
                child: Text(
                  'Learn more about certificates...',
                  style: theme.textTheme.small.copyWith(
                    color: theme.colorScheme.primary,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          ShadButton.outline(
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(context).pop(),
          ),
          ShadButton(
            child: const Text('Register'),
            onPressed: () {
              mumbleService.registerSelf();
              Navigator.of(context).pop();
              ShadToaster.of(context).show(
                const ShadToast(
                  title: Text('Registration Request Sent'),
                  description: Text('The server will process your registration.'),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class NoticeButton extends StatefulWidget {
  final String title;
  final String notice;
  final IconData icon;

  const NoticeButton({
    super.key,
    required this.title,
    required this.notice,
    required this.icon,
  });

  @override
  State<NoticeButton> createState() => _NoticeButtonState();
}

class _NoticeButtonState extends State<NoticeButton> {
  final controller = ShadPopoverController();
  Timer? _hideTimer;

  @override
  void dispose() {
    _hideTimer?.cancel();
    controller.dispose();
    super.dispose();
  }

  void _showPopover() {
    _hideTimer?.cancel();
    if (!controller.isOpen) controller.show();
  }

  void _hidePopover() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 200), () {
      if (mounted) controller.hide();
    });
  }

  void _showImageModal(String imageUrl) {
    showShadDialog(
      context: context,
      builder: (context) => ShadDialog(
        title: const Text('Image Preview'),
        description: const Text('Click outside to close'),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.7,
            maxWidth: MediaQuery.of(context).size.width * 0.8,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: InteractiveViewer(
              child: imageUrl.startsWith('data:image')
                  ? Image.memory(
                      base64Decode(imageUrl.split(',').last),
                      fit: BoxFit.contain,
                    )
                  : Image.network(imageUrl, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    return MouseRegion(
      onEnter: (_) => _showPopover(),
      onExit: (_) => _hidePopover(),
      child: ShadPopover(
        controller: controller,
        popover: (context) => MouseRegion(
          onEnter: (_) => _showPopover(),
          onExit: (_) => _hidePopover(),
          child: Container(
            width: 320,
            constraints: const BoxConstraints(maxHeight: 400),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        widget.icon,
                        size: 14,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        widget.title,
                        style: theme.textTheme.small.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 16),
                  HtmlWidget(
                    widget.notice,
                    onTapImage: (imageData) {
                      _showImageModal(imageData.sources.first.url);
                    },
                    onTapUrl: (url) async {
                      final uri = Uri.parse(url);
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(uri);
                      }
                      return true;
                    },
                    textStyle: theme.textTheme.small.copyWith(
                      color: theme.colorScheme.foreground.withValues(
                        alpha: 0.9,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        child: ShadButton.ghost(
          padding: EdgeInsets.zero,
          width: 24,
          height: 24,
          onPressed: () => controller.toggle(),
          child: Icon(
            widget.icon,
            size: 14,
            color: theme.colorScheme.primary.withValues(alpha: 0.6),
          ),
        ),
      ),
    );
  }
}

class _ArrowIntent extends Intent {
  final TraversalDirection direction;
  const _ArrowIntent.up() : direction = TraversalDirection.up;
  const _ArrowIntent.down() : direction = TraversalDirection.down;
  const _ArrowIntent.left() : direction = TraversalDirection.left;
  const _ArrowIntent.right() : direction = TraversalDirection.right;
}

class _EnterIntent extends Intent {
  const _EnterIntent();
}

class ZoomableAvatar extends StatefulWidget {
  final Uint8List avatar;
  final double size;
  final Color statusColor;

  const ZoomableAvatar({
    super.key,
    required this.avatar,
    required this.size,
    required this.statusColor,
  });

  @override
  State<ZoomableAvatar> createState() => _ZoomableAvatarState();
}

class _ZoomableAvatarState extends State<ZoomableAvatar>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;
  OverlayEntry? _overlayEntry;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _scaleAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutCubic,
    );
  }

  void _showOverlay() {
    if (_overlayEntry != null) return;

    final RenderBox renderBox = context.findRenderObject() as RenderBox;
    final Offset position = renderBox.localToGlobal(Offset.zero);
    final Size size = renderBox.size;

    _overlayEntry = OverlayEntry(
      builder: (context) {
        return GestureDetector(
          onTap: _hideOverlay,
          behavior: HitTestBehavior.translucent,
          child: Stack(
            children: [
              Positioned(
                left: position.dx - (size.width * 2) / 2,
                top: position.dy - (size.height * 2) / 2,
                child: IgnorePointer(
                  child: ScaleTransition(
                    scale: _scaleAnimation,
                    child: Material(
                      type: MaterialType.transparency,
                      child: Container(
                        width: size.width * 3,
                        height: size.height * 3,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: widget.statusColor,
                            width: 4,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.5),
                              blurRadius: 16,
                              spreadRadius: 4,
                            ),
                          ],
                          image: DecorationImage(
                            image: MemoryImage(widget.avatar),
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );

    Overlay.of(context).insert(_overlayEntry!);
    _controller.forward();
  }

  void _hideOverlay() {
    if (_overlayEntry == null) return;
    _controller.reverse().then((_) {
      _overlayEntry?.remove();
      _overlayEntry = null;
    });
  }

  @override
  void dispose() {
    _hideOverlay();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        if (_overlayEntry == null) {
          _showOverlay();
        } else {
          _hideOverlay();
        }
      },
      onLongPress: () {
        if (_overlayEntry == null) {
          _showOverlay();
        }
      },
      child: MouseRegion(
        onEnter: (_) => _showOverlay(),
        onExit: (_) => _hideOverlay(),
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            image: DecorationImage(
              image: MemoryImage(widget.avatar),
              fit: BoxFit.cover,
            ),
          ),
        ),
      ),
    );
  }
}
