import 'dart:io';

import 'package:basic_utils/basic_utils.dart' show CryptoUtils;
import 'package:rumble/models/server.dart';

/// Thrown instead of logging in when a server does not show the certificate it
/// had before. Your password has not been sent yet.
class ServerCertificateChanged implements Exception {
  const ServerCertificateChanged(this.server, this.fingerprint, this.validFrom);

  final MumbleServer server;

  /// SHA-256 of the certificate it shows now
  final String fingerprint;
  final DateTime validFrom;

  @override
  String toString() => 'The certificate of ${server.name} has changed.';
}

/// Most Mumble servers have a certificate they made themselves, which nobody
/// vouches for. So a server is trusted the first time, and has to show the same
/// one from then on.
class CertificateCheck {
  /// [known] are the fingerprints from last time. Null for a server you have
  /// never been to, empty for one that an authority vouched for.
  CertificateCheck(this.known);

  final Set<String>? known;

  /// What was let through although nobody vouches for it. Can be more than one:
  /// a complaint may be about the issuer or about the server itself.
  final seen = <String>{};

  X509Certificate? _refused;

  /// Asked for each certificate that the system does not trust
  bool accept(X509Certificate certificate) {
    final fingerprint = _fingerprint(certificate);
    if (known != null && !known!.contains(fingerprint)) {
      _refused = certificate;
      return false;
    }
    seen.add(fingerprint);
    return true;
  }

  ServerCertificateChanged? changeOf(MumbleServer server) {
    final refused = _refused;
    if (refused == null) return null;
    return ServerCertificateChanged(
      server,
      _fingerprint(refused),
      refused.startValidity,
    );
  }

  static String _fingerprint(X509Certificate certificate) =>
      CryptoUtils.getHash(certificate.der);
}
