import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:rumble/models/hotkey_action.dart';
import 'package:rumble/services/settings_service.dart';
import 'package:rumble/services/mumble_service.dart';
import 'package:rumble/components/settings/tabs/audio_input_tab.dart';
import 'package:rumble/components/settings/tabs/audio_output_tab.dart';
import 'package:rumble/components/settings/tabs/general_tab.dart';
import 'package:rumble/components/settings/tabs/hotkey_tab.dart';
import 'package:rumble/components/settings/tabs/certificate_tab.dart';
import 'package:rumble/components/settings/tabs/about_tab.dart';
import 'package:rumble/components/ptt_button.dart';
import 'package:package_info_plus/package_info_plus.dart';

// Component: settings-dialog
class SettingsDialog extends StatefulWidget {
  final SettingsService settings;
  final MumbleService mumbleService;
  final String? initialTab;
  final Function(BuildContext, SettingsService, {HotkeyAction? action})
  onShowHotkeyRecorder;

  const SettingsDialog({
    super.key,
    required this.settings,
    required this.mumbleService,
    required this.onShowHotkeyRecorder,
    this.initialTab,
  });

  @override
  State<SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<SettingsDialog>
    with SingleTickerProviderStateMixin {
  static const _items = <({IconData icon, String id, String label})>[
    (id: 'general', label: 'General', icon: LucideIcons.settings),
    (id: 'hotkeys', label: 'Hotkeys', icon: LucideIcons.keyboard),
    (id: 'audioInput', label: 'Audio Input', icon: LucideIcons.mic),
    (id: 'audioOutput', label: 'Audio Output', icon: LucideIcons.volume2),
    (id: 'certificates', label: 'Certificates', icon: LucideIcons.shieldCheck),
    (id: 'about', label: 'About', icon: LucideIcons.info),
  ];

  String? _currentTab;
  // The sub-page on screen in the narrow layout. It outlives _currentTab while
  // the page slides back out.
  String? _openPage;
  late final AnimationController _slide;
  String _version = '';

  bool _isMobile(BuildContext context) {
    return MediaQuery.of(context).size.width < 600;
  }

  @override
  void initState() {
    super.initState();
    _currentTab = widget.initialTab;
    _openPage = widget.initialTab;
    _slide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      value: widget.initialTab == null ? 0 : 1,
    );
    _slide.addStatusListener((status) {
      if (status == AnimationStatus.dismissed && mounted) {
        setState(() => _openPage = null);
      }
    });
    // Refresh devices whenever the dialog is opened to catch new ones
    widget.mumbleService.refreshInputDevices();
    widget.mumbleService.refreshOutputDevices();
    _loadPackageInfo();
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  Future<void> _loadPackageInfo() async {
    final info = await PackageInfo.fromPlatform();
    if (mounted) {
      setState(() => _version = info.version);
    }
  }

  void _openTab(String id) {
    setState(() {
      _currentTab = id;
      _openPage = id;
    });
    _slide.forward();
  }

  void _closeTab() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _currentTab = null);
    _slide.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return _isMobile(context) ? _buildMobile(context) : _buildDesktop(context);
  }

  Widget _buildDesktop(BuildContext context) {
    final theme = ShadTheme.of(context);
    final dialogHeight = MediaQuery.of(context).size.height * 0.8;

    return ShadDialog(
      padding: EdgeInsets.zero,
      radius: const BorderRadius.all(Radius.circular(16)),
      removeBorderRadiusWhenTiny: false,
      closeIconPosition: const ShadPosition(top: 12, right: 12),
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * 0.6,
        maxHeight: dialogHeight,
      ),
      child: SafeArea(
        top: false,
        bottom: false,
        child: SizedBox(
          height: dialogHeight,
          child: Column(
            children: [
              // Headline is fixed within this column
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                child: Row(
                  children: [
                    Text(
                      'Settings',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: _buildDesktopContent(_currentTab ?? 'general')),
              // Footer is fixed within this column
              _buildFooter(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopContent(String effectiveTab) {
    final theme = ShadTheme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Sidebar
        Container(
          width: 200,
          decoration: BoxDecoration(
            border: Border(
              right: BorderSide(color: theme.colorScheme.border),
            ),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: _items.map((item) {
                final isSelected = effectiveTab == item.id;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: ShadButton.ghost(
                    onPressed: () {
                      // Keeps the page open if the window is made narrow
                      _slide.value = 1;
                      setState(() {
                        _currentTab = item.id;
                        _openPage = item.id;
                      });
                    },
                    width: double.infinity,
                    gap: 12,
                    mainAxisAlignment: MainAxisAlignment.start,
                    backgroundColor: isSelected
                        ? theme.colorScheme.accent
                        : Colors.transparent,
                    pressedBackgroundColor: theme.colorScheme.accent,
                    leading: Icon(item.icon, size: 16),
                    child: Text(
                      item.label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: isSelected
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        // Content
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _buildTabContent(effectiveTab),
          ),
        ),
      ],
    );
  }

  Widget _buildFooter(ShadThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: theme.colorScheme.border),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (_version.isNotEmpty)
            Text(
              'Rumble v$_version',
              style: theme.textTheme.muted.copyWith(fontSize: 12),
            )
          else
            const SizedBox.shrink(),
          ShadButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  // Narrow screens: a full-screen list of categories. A category's page slides
  // in over the list from the right.
  Widget _buildMobile(BuildContext context) {
    final theme = ShadTheme.of(context);
    final openPage = _openPage;

    return PopScope(
      // The system back button leaves the page first, then the settings
      canPop: _currentTab == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _closeTab();
      },
      child: Material(
        color: theme.colorScheme.background,
        // The same text style the dialog gives its content on wide screens
        textStyle: theme.textTheme.muted.copyWith(
          color: theme.colorScheme.mutedForeground,
        ),
        child: SafeArea(
          child: Padding(
            // Stay above the on-screen keyboard
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              children: [
                Expanded(
                  child: ClipRect(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _buildCategoryList(theme),
                        if (openPage != null)
                          SlideTransition(
                            position:
                                Tween(
                                      begin: const Offset(1, 0),
                                      end: Offset.zero,
                                    )
                                    .chain(
                                      CurveTween(curve: Curves.easeOutCubic),
                                    )
                                    .animate(_slide),
                            child: _buildPage(theme, openPage),
                          ),
                      ],
                    ),
                  ),
                ),
                _buildPttBar(theme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileHeader(
    ShadThemeData theme, {
    required String title,
    required Key backKey,
    required VoidCallback onBack,
  }) {
    return Container(
      height: 64,
      padding: const EdgeInsets.only(left: 20, right: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.colorScheme.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.foreground,
              ),
            ),
          ),
          ShadButton.ghost(
            key: backKey,
            height: 48,
            gap: 8,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            onPressed: onBack,
            leading: const Icon(LucideIcons.arrowLeft, size: 20),
            child: const Text('Back', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryList(ShadThemeData theme) {
    return AnimatedBuilder(
      animation: _slide,
      // Once a page covers it, the list is neither painted nor focusable
      builder: (context, child) => Offstage(
        offstage: _slide.isCompleted,
        child: ExcludeFocus(excluding: _openPage != null, child: child!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildMobileHeader(
            theme,
            title: 'Settings',
            backKey: const ValueKey('settings-back'),
            onBack: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                for (final item in _items) _buildCategoryRow(theme, item),
                if (_version.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'Rumble v$_version',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.muted.copyWith(fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryRow(
    ShadThemeData theme,
    ({IconData icon, String id, String label}) item,
  ) {
    final accent = theme.colorScheme.accent;
    // Stays highlighted while its page is open, and fades out on the way back
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: _openPage == item.id ? accent : accent.withValues(alpha: 0),
        border: Border(bottom: BorderSide(color: theme.colorScheme.border)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('settings-row-${item.id}'),
          onTap: () => _openTab(item.id),
          highlightColor: accent,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                children: [
                  Icon(
                    item.icon,
                    size: 20,
                    color: theme.colorScheme.foreground,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      item.label,
                      style: theme.textTheme.small.copyWith(
                        fontSize: 16,
                        color: theme.colorScheme.foreground,
                      ),
                    ),
                  ),
                  Icon(
                    LucideIcons.chevronRight,
                    size: 20,
                    color: theme.colorScheme.mutedForeground,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPage(ShadThemeData theme, String id) {
    return ColoredBox(
      key: ValueKey('settings-page-$id'),
      color: theme.colorScheme.background,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildMobileHeader(
            theme,
            title: _items.firstWhere((i) => i.id == id).label,
            backKey: const ValueKey('settings-page-back'),
            onBack: _closeTab,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: _buildTabContent(id, showTitle: false),
            ),
          ),
        ],
      ),
    );
  }

  // Push-to-talk stays within reach while connected, below the pages
  Widget _buildPttBar(ShadThemeData theme) {
    return ListenableBuilder(
      listenable: widget.mumbleService,
      builder: (context, _) {
        if (!widget.mumbleService.isConnected) return const SizedBox.shrink();
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: theme.colorScheme.border)),
          ),
          child: Center(
            child: PushToTalkButton(
              service: widget.mumbleService,
              width: 180,
              height: 48,
            ),
          ),
        );
      },
    );
  }

  Widget _buildTabContent(String tab, {bool showTitle = true}) {
    switch (tab) {
      case 'audioInput':
        return AudioInputTab(
          showTitle: showTitle,
          settings: widget.settings,
          mumbleService: widget.mumbleService,
          onUpdate: setState,
        );
      case 'audioOutput':
        return AudioOutputTab(
          showTitle: showTitle,
          settings: widget.settings,
          mumbleService: widget.mumbleService,
          onUpdate: setState,
        );
      case 'general':
        return GeneralTab(settings: widget.settings, onUpdate: setState);
      case 'hotkeys':
        return HotkeyTab(
          settings: widget.settings,
          onUpdate: setState,
          onShowHotkeyRecorder: widget.onShowHotkeyRecorder,
        );
      case 'certificates':
        return CertificateTab(onUpdate: setState);
      case 'about':
        return const AboutTab();
      default:
        return const SizedBox.shrink();
    }
  }
}
