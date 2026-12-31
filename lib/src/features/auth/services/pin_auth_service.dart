import 'dart:convert';
import 'dart:typed_data';

import 'package:core_crypto/core_crypto.dart';
import 'package:core_storage/core_storage.dart';
import 'package:reflect/src/core/clock.dart';
import 'package:reflect/src/core/interfaces/journal_file_store.dart';
import 'package:reflect/src/core/interfaces/key_derivation.dart';
import 'package:reflect/src/core/storage_keys.dart';

/// Result of a PIN unlock attempt.
sealed class UnlockResult {
  const UnlockResult();
}

final class UnlockSuccess extends UnlockResult {
  const UnlockSuccess({required this.key, required this.salt});

  final Uint8List key;
  final Uint8List salt;
}

/// A successful change of the data key (new PIN, or a recovery reset).
/// [previousKey] still decrypts whatever the caller re-encrypts outside the
/// journal file (photo attachments); the caller zeroes it afterwards.
final class RekeySuccess extends UnlockSuccess {
  const RekeySuccess({
    required super.key,
    required super.salt,
    required this.previousKey,
  });

  final Uint8List previousKey;
}

final class UnlockWrongPin extends UnlockResult {
  const UnlockWrongPin({required this.failedAttempts, this.cooldown});

  final int failedAttempts;

  /// Non-null when this failure triggered a lockout.
  final Duration? cooldown;
}

final class UnlockCoolingDown extends UnlockResult {
  const UnlockCoolingDown({required this.remaining});

  final Duration remaining;
}

/// PIN authentication and key lifecycle.
///
/// The data key is derived from the PIN with Argon2id and a per-user random
/// salt. The PIN itself is never stored; correctness is verified by
/// decrypting a known sentinel that was encrypted with the derived key
/// (AES-GCM authentication makes a wrong key fail loudly).
///
/// A recovery key (see [RecoveryKey]) wraps the current data key with
/// [SecretWrapper]; only the wrap is stored. It resets a forgotten PIN by
/// unwrapping the data key and re-keying under the new PIN. Changing the PIN
/// changes the data key, which the recovery key cannot follow without being
/// typed again, so a PIN change drops the wrap and the caller issues a new
/// recovery key. Until it does, one is offered at the next unlock.
final class PinAuthService {
  PinAuthService({
    required ISecureStorage storage,
    required IKeyDerivation keyDerivation,
    required CipherService cipher,
    required IJournalFileStore fileStore,
    required Clock clock,
    SecretWrapper wrapper = const SecretWrapper(),
  })  : _storage = storage,
        _kdf = keyDerivation,
        _cipher = cipher,
        _fileStore = fileStore,
        _clock = clock,
        _wrapper = wrapper;

  final ISecureStorage _storage;
  final IKeyDerivation _kdf;
  final CipherService _cipher;
  final IJournalFileStore _fileStore;
  final Clock _clock;
  final SecretWrapper _wrapper;

  static const String _sentinel = 'reflect:verifier:v1';
  static const int minPinLength = 6;
  static const int maxFreeAttempts = 5;
  static const Duration baseCooldown = Duration(seconds: 30);
  static const Duration maxCooldown = Duration(minutes: 15);

  Future<bool> hasPin() async =>
      await _storage.read(key: ReflectKeys.verifier) != null;

  /// Whether [key] decrypts the stored verifier (used by biometric unlock
  /// to validate a key restored from secure storage).
  Future<bool> verifyKey(Uint8List key) => _verifierMatches(key);

  /// Clears the failed-attempt counter and any active cooldown (called after
  /// any successful authentication, PIN or biometric).
  Future<void> resetAttempts() => _resetAttempts();

  /// The stored key-derivation salt, or null before setup.
  Future<Uint8List?> currentSalt() async {
    final raw = await _storage.read(key: ReflectKeys.salt);
    return raw == null ? null : Uint8List.fromList(base64Decode(raw));
  }

  /// Creates the vault on first run. Returns the derived data key.
  Future<UnlockSuccess> setupPin(String pin) async {
    assert(pin.length >= minPinLength, 'PIN must be at least 6 digits');
    final salt = await _cipher.generateSalt();
    final key = await _kdf.deriveKey(pin: pin, salt: salt);
    await _writeVerifier(key, salt);
    await _storage.write(key: ReflectKeys.salt, value: base64Encode(salt));
    await _resetAttempts();
    return UnlockSuccess(key: key, salt: salt);
  }

  /// Attempts to unlock with [pin], enforcing the escalating cooldown.
  Future<UnlockResult> unlock(String pin) async {
    final remaining = await cooldownRemaining();
    if (remaining > Duration.zero) {
      return UnlockCoolingDown(remaining: remaining);
    }

    final saltRaw = await _storage.read(key: ReflectKeys.salt);
    if (saltRaw == null) {
      throw StateError('No PIN configured');
    }
    final salt = Uint8List.fromList(base64Decode(saltRaw));
    final key = await _kdf.deriveKey(pin: pin, salt: salt);

    if (await _verifierMatches(key)) {
      await _resetAttempts();
      return UnlockSuccess(key: key, salt: salt);
    }

    _zero(key);
    return _recordFailure();
  }

  Future<UnlockWrongPin> _recordFailure() async {
    final attempts = await _failedAttempts() + 1;
    await _storage.write(
      key: ReflectKeys.failedAttempts,
      value: attempts.toString(),
    );

    Duration? cooldown;
    if (attempts >= maxFreeAttempts) {
      cooldown = cooldownFor(attempts);
      final until = _clock.now().add(cooldown);
      await _storage.write(
        key: ReflectKeys.lockoutUntil,
        value: until.millisecondsSinceEpoch.toString(),
      );
    }
    return UnlockWrongPin(failedAttempts: attempts, cooldown: cooldown);
  }

  /// Escalating cooldown: 30s at the 5th failure, doubling per extra failure,
  /// capped at 15 minutes.
  static Duration cooldownFor(int failedAttempts) {
    if (failedAttempts < maxFreeAttempts) return Duration.zero;
    final exponent = failedAttempts - maxFreeAttempts;
    var seconds = baseCooldown.inSeconds;
    for (var i = 0; i < exponent; i++) {
      seconds *= 2;
      if (seconds >= maxCooldown.inSeconds) return maxCooldown;
    }
    return Duration(seconds: seconds);
  }

  Future<Duration> cooldownRemaining() async {
    final raw = await _storage.read(key: ReflectKeys.lockoutUntil);
    if (raw == null) return Duration.zero;
    final until = DateTime.fromMillisecondsSinceEpoch(int.parse(raw));
    final diff = until.difference(_clock.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  /// Changes the PIN: verifies [oldPin], then re-keys (see [_rekey]).
  Future<UnlockResult> changePin({
    required String oldPin,
    required String newPin,
  }) async {
    final result = await unlock(oldPin);
    if (result is! UnlockSuccess) return result;
    return changePinWithKey(currentKey: result.key, newPin: newPin);
  }

  /// Changes the PIN for a session whose data key is already in memory
  /// (identity proven by a fresh biometric prompt or the old PIN).
  Future<RekeySuccess> changePinWithKey({
    required Uint8List currentKey,
    required String newPin,
  }) async {
    if (!await _verifierMatches(currentKey)) {
      throw StateError('The session key does not match the verifier');
    }
    final result = await _rekey(currentKey, newPin);
    if (await hasRecoveryKey()) await dropRecoveryKey();
    return result;
  }

  /// Whether a recovery key is set.
  Future<bool> hasRecoveryKey() async =>
      await _storage.read(key: ReflectKeys.recoveryWrap) != null;

  /// True when there is no recovery key and none was offered yet.
  Future<bool> recoveryOfferDue() async =>
      !await hasRecoveryKey() &&
      await _storage.read(key: ReflectKeys.recoveryOffered) == null;

  /// Removes the recovery key, so that one is offered again.
  Future<void> dropRecoveryKey() async {
    await _storage.delete(key: ReflectKeys.recoveryWrap);
    await _storage.delete(key: ReflectKeys.recoveryOffered);
  }

  /// Records that the one-time recovery-key offer was shown.
  Future<void> markRecoveryOffered() =>
      _storage.write(key: ReflectKeys.recoveryOffered, value: '1');

  /// Creates a recovery key for [dataKey], replacing any earlier one (which
  /// stops working). Returns it in display form; it is not stored.
  Future<String> createRecoveryKey(Uint8List dataKey) async {
    if (!await _verifierMatches(dataKey)) {
      throw StateError('The session key does not match the verifier');
    }
    final recoveryKey = RecoveryKey.generate();
    await _storage.write(
      key: ReflectKeys.recoveryWrap,
      value: await _wrapper.wrap(
        secret: dataKey,
        passphrase: RecoveryKey.normalize(recoveryKey)!,
      ),
    );
    return recoveryKey;
  }

  /// Forgotten PIN: unwraps the data key with [recoveryKey] and re-keys
  /// under [newPin]; the same recovery key keeps working. Shares the PIN
  /// cooldown.
  Future<UnlockResult> resetPinWithRecoveryKey({
    required String recoveryKey,
    required String newPin,
  }) async {
    final remaining = await cooldownRemaining();
    if (remaining > Duration.zero) {
      return UnlockCoolingDown(remaining: remaining);
    }
    final wrapped = await _storage.read(key: ReflectKeys.recoveryWrap);
    final normalized = RecoveryKey.normalize(recoveryKey);
    final key = wrapped == null || normalized == null
        ? null
        : await _wrapper.unwrap(wrapped: wrapped, passphrase: normalized);
    if (key == null || !await _verifierMatches(key)) return _recordFailure();

    final result = await _rekey(key, newPin);
    await _storage.write(
      key: ReflectKeys.recoveryWrap,
      value: await _wrapper.wrap(secret: result.key, passphrase: normalized!),
    );
    await _resetAttempts();
    return result;
  }

  /// Derives a fresh salt + key from [newPin] and re-encrypts the journal
  /// file and verifier with it. The old key can no longer decrypt them.
  Future<RekeySuccess> _rekey(Uint8List oldKey, String newPin) async {
    final newSalt = await _cipher.generateSalt();
    final newKey = await _kdf.deriveKey(pin: newPin, salt: newSalt);

    // Re-encrypt the journal blob in memory first, then persist.
    final existing = await _fileStore.read();
    if (existing != null) {
      final plaintext = await _cipher.decrypt(
        payload: EncryptedPayload.fromBytes(existing),
        keyBytes: oldKey,
      );
      final reEncrypted = await _cipher.encrypt(
        plaintext: plaintext,
        keyBytes: newKey,
        salt: newSalt,
      );
      await _fileStore.write(reEncrypted.toBytes());
    }

    await _writeVerifier(newKey, newSalt);
    await _storage.write(key: ReflectKeys.salt, value: base64Encode(newSalt));
    return RekeySuccess(key: newKey, salt: newSalt, previousKey: oldKey);
  }

  /// Erases the journal file and all Reflect secure-storage keys.
  Future<void> eraseAll() async {
    await _fileStore.delete();
    for (final key in ReflectKeys.all) {
      await _storage.delete(key: key);
    }
  }

  Future<int> _failedAttempts() async {
    final raw = await _storage.read(key: ReflectKeys.failedAttempts);
    return raw == null ? 0 : int.parse(raw);
  }

  Future<void> _resetAttempts() async {
    await _storage.delete(key: ReflectKeys.failedAttempts);
    await _storage.delete(key: ReflectKeys.lockoutUntil);
  }

  Future<void> _writeVerifier(Uint8List key, Uint8List salt) async {
    final payload = await _cipher.encrypt(
      plaintext: _sentinel,
      keyBytes: key,
      salt: salt,
    );
    await _storage.write(
      key: ReflectKeys.verifier,
      value: base64Encode(payload.toBytes()),
    );
  }

  Future<bool> _verifierMatches(Uint8List key) async {
    final raw = await _storage.read(key: ReflectKeys.verifier);
    if (raw == null) return false;
    try {
      final plaintext = await _cipher.decrypt(
        payload: EncryptedPayload.fromBytes(base64Decode(raw)),
        keyBytes: key,
      );
      return plaintext == _sentinel;
    } catch (_) {
      // AES-GCM MAC verification failed: wrong key.
      return false;
    }
  }

  static void _zero(Uint8List bytes) => bytes.fillRange(0, bytes.length, 0);
}
