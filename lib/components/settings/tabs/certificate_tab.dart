import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:provider/provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:rumble/services/certificate_service.dart';
import 'package:rumble/components/rumble_tooltip.dart';

// Brand Colors (Moved here or should be in a global theme file)
const kBrandGreen = Color(0xFF64FFDA);

// Component: certificate-tab
class CertificateTab extends StatelessWidget {
  final StateSetter onUpdate;

  const CertificateTab({super.key, required this.onUpdate});

  @override
  Widget build(BuildContext context) {
    final certService = Provider.of<CertificateService>(context);
    final theme = ShadTheme.of(context);

    // Scrolls as a whole: with big text the explanation and the buttons alone
    // are taller than a phone
    return SingleChildScrollView(
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: theme.colorScheme.muted.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.colorScheme.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(LucideIcons.shieldCheck, size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Why use Identity Certificates?',
                      style: theme.textTheme.small.copyWith(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text.rich(
                TextSpan(
                  style: theme.textTheme.muted.copyWith(fontSize: 13, height: 1.5),
                  children: [
                    const TextSpan(text: 'Certificates act as your digital passport. They allow servers to recognize you across sessions, enabling:\n\n'),
                    _bulletPoint(context, [
                      const TextSpan(text: '• '),
                      TextSpan(text: 'Permanent Registration', style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
                      const TextSpan(text: ' on servers without passwords.'),
                    ]),
                    _bulletPoint(context, [
                      const TextSpan(text: '• '),
                      const TextSpan(text: 'Retaining your '),
                      TextSpan(text: 'Avatar', style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
                      const TextSpan(text: ' and '),
                      TextSpan(text: 'User Comment', style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
                      const TextSpan(text: ' automatically.'),
                    ]),
                    _bulletPoint(context, [
                      const TextSpan(text: '• '),
                      const TextSpan(text: 'Persistent '),
                      TextSpan(text: 'Administrative Permissions', style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
                      const TextSpan(text: ' and channel access.'),
                    ]),
                    _bulletPoint(context, [
                      const TextSpan(text: '• '),
                      TextSpan(text: 'Server-side '),
                      TextSpan(text: 'Volume Settings', style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
                      const TextSpan(text: ' (others don\'t have to re-adjust you).'),
                    ]),
                    _bulletPoint(context, [
                      const TextSpan(text: '• '),
                      TextSpan(text: 'Multi-Server Identity', style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.bold)),
                      const TextSpan(text: '—use one certificate for all your favorite servers.'),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, constraints) {
            return Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                const Text(
                  'Identity Certificates',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RumbleTooltip(
                      message:
                          'Import an existing identity certificate from a .p12 or .pfx file',
                      child: ShadButton.outline(
                        size: ShadButtonSize.sm,
                        onPressed: () async {
                        final result = await FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['p12', 'pfx'],
                        );
                        if (result.isNotEmpty &&
                            result.single.path != null) {
                          final data = await File(
                            result.single.path!,
                          ).readAsBytes();

                          final name = result.single.name;

                          if (!context.mounted) return;
                          String? password;
                          await showShadDialog(
                            context: context,
                            builder: (context) => ShadDialog(
                              title: const Text('Certificate Password'),
                              description: const Text(
                                'Enter the password for the PKCS#12 file (leave empty if none).',
                              ),
                              actions: [
                                ShadButton(
                                  onPressed: () => Navigator.of(context).pop(),
                                  child: const Text('Import'),
                                ),
                              ],
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ShadInput(
                                    placeholder: const Text('Password'),
                                    obscureText: true,
                                    onChanged: (v) => password = v,
                                  ),
                                ],
                              ),
                            ),
                          );

                          final cert = await certService.importFromP12(data, password, name);
                          
                          if (!context.mounted) return;
                          
                          if (cert == null) {
                            ShadToaster.of(context).show(
                              const ShadToast.destructive(
                                title: Text('Import Failed'),
                                description: Text('Could not import the certificate. Please check the password or the file format.'),
                              ),
                            );
                          } else {
                            ShadToaster.of(context).show(
                              const ShadToast(
                                title: Text('Import Successful'),
                                description: Text('Certificate imported successfully.'),
                              ),
                            );
                          }
                          
                          onUpdate(() {});
                        }
                      },
                      child: const Text('Import P12'),
                    ),
                  ),
                    const SizedBox(width: 8),
                    RumbleTooltip(
                      message: 'Generate a new self-signed identity certificate',
                      child: ShadButton(
                        size: ShadButtonSize.sm,
                        onPressed: () async {
                          await certService.generateCertificate('My Mumble Cert');
                          onUpdate(() {});
                        },
                        child: const Text('Generate'),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 20),
        _buildCertificateList(context, certService, theme),
      ],
      ),
    );
  }

  Widget _buildCertificateList(
    BuildContext context,
    CertificateService certService,
    ShadThemeData theme,
  ) {
    if (certService.certificates.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Text('No certificates found.'),
        ),
      );
    }

    return ListView.builder(
      // Part of the page's scrolling
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: certService.certificates.length,
      itemBuilder: (context, index) {
        final cert = certService.certificates[index];
        final isDefault = cert.id == certService.defaultCertificateId;
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.border),
            borderRadius: BorderRadius.circular(8),
            color: isDefault
                ? theme.colorScheme.primary.withValues(alpha: 0.05)
                : null,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2.0),
                      child: IntrinsicWidth(
                        child: ShadInput(
                          initialValue: cert.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                          padding: EdgeInsets.zero,
                          decoration: const ShadDecoration(
                            border: ShadBorder.none,
                          ),
                          onSubmitted: (val) {
                            if (val.trim().isNotEmpty && val != cert.name) {
                              certService.renameCertificate(cert.id, val.trim());
                              onUpdate(() {});
                            }
                          },
                        ),
                      ),
                    ),
                    Text(
                      'Created: ${cert.createdAt.toString().split('.')[0]}',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  RumbleTooltip(
                    message: 'Set as default',
                    child: ShadButton.ghost(
                      size: ShadButtonSize.sm,
                      onPressed: () {
                        certService.setDefaultCertificate(cert.id);
                        onUpdate(() {});
                      },
                      child: Icon(
                        isDefault
                            ? LucideIcons.circleCheck
                            : LucideIcons.circle,
                        size: 16,
                        color: isDefault ? kBrandGreen : null,
                      ),
                    ),
                  ),
                  RumbleTooltip(
                    message: 'Export P12',
                    child: ShadButton.ghost(
                      size: ShadButtonSize.sm,
                      onPressed: () async {
                        final p12Data = certService.exportToP12(cert, null);
                        await FilePicker.saveFile(
                          fileName: '${cert.name}.p12',
                          bytes: p12Data,
                          type: FileType.custom,
                          allowedExtensions: ['p12'],
                        );
                      },
                      child: const Icon(LucideIcons.download, size: 16),
                    ),
                  ),
                  RumbleTooltip(
                    message: 'Delete',
                    child: ShadButton.ghost(
                      size: ShadButtonSize.sm,
                      onPressed: () {
                        final certId = cert.id;
                        final certName = cert.name;
                        certService.hideCertificate(certId);
                        onUpdate(() {});
                        bool undone = false;
                        ShadToaster.of(context).show(
                          ShadToast(
                            title: Text('Deleted $certName'),
                            action: ShadButton.outline(
                              size: ShadButtonSize.sm,
                              onPressed: () {
                                undone = true;
                                certService.unhideCertificate(certId);
                                onUpdate(() {});
                                ShadToaster.of(context).hide();
                              },
                              child: const Text('Undo'),
                            ),
                          ),
                        );
                        Future.delayed(const Duration(seconds: 5), () {
                          if (!undone) certService.deleteCertificate(certId);
                        });
                      },
                      child: Icon(
                        LucideIcons.trash2,
                        size: 16,
                        color: theme.colorScheme.destructive,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  TextSpan _bulletPoint(BuildContext context, List<InlineSpan> children) {
    return TextSpan(
      children: [
        ...children,
        const TextSpan(text: '\n'),
      ],
    );
  }
}
