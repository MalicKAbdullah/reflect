/// Secure-storage keys used by Reflect. Namespaced to avoid clashing with
/// sibling apps that share the core packages.
abstract final class ReflectKeys {
  static const String salt = 'reflect_salt';
  static const String verifier = 'reflect_verifier';
  static const String failedAttempts = 'reflect_failed_attempts';
  static const String lockoutUntil = 'reflect_lockout_until';
  static const String autoLockSeconds = 'reflect_auto_lock_seconds';
  static const String biometricEnabled = 'reflect_biometric_enabled';
  static const String biometricKey = 'reflect_biometric_key';
  static const String writingGoal = 'reflect_writing_goal';
  static const String dailyReminder = 'reflect_daily_reminder';
  static const String onboardingSeen = 'reflect_onboarding_seen';
  static const String recoveryWrap = 'reflect_recovery_wrap';
  static const String recoveryOffered = 'reflect_recovery_offered';
  static const String updateAutoCheck = 'reflect_update_autocheck';

  /// Written by core_backup's AutoBackupService under the prefix `reflect`.
  static const List<String> autoBackup = [
    'reflect_backup_interval',
    'reflect_backup_folder_uri',
    'reflect_backup_folder_name',
    'reflect_backup_passphrase',
    'reflect_backup_last_at',
    'reflect_backup_last_error',
  ];

  static const List<String> all = [
    salt,
    verifier,
    failedAttempts,
    lockoutUntil,
    autoLockSeconds,
    biometricEnabled,
    biometricKey,
    writingGoal,
    dailyReminder,
    onboardingSeen,
    recoveryWrap,
    recoveryOffered,
    updateAutoCheck,
    ...autoBackup,
  ];
}
