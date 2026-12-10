import 'app_failure.dart';

class CoreBuildContract {
  const CoreBuildContract({
    required this.version,
    required this.identity,
    required this.registry,
    required this.allSources,
  });
  final String version, identity, registry;
  final bool allSources;

  void validate(Map<String, dynamic> core) {
    if (core['version'] != version ||
        identity.isEmpty ||
        core['buildIdentity'] != identity ||
        core['sourceRegistry'] != registry ||
        core['allSources'] != allSources) {
      throw AppFailure(
        '應用程式與原生核心不是同一組安裝套件，請重新下載並解壓完整套件後開啟。',
        code: 'core_build_mismatch',
      );
    }
  }
}
