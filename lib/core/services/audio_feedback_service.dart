import 'package:audioplayers/audioplayers.dart';

/// Singleton service for playing audio feedback during barcode scanning,
/// mirroring the sound behaviour from the Odoo OWL barcode interface.
class AudioFeedbackService {
  static final AudioFeedbackService _instance =
      AudioFeedbackService._internal();

  factory AudioFeedbackService() => _instance;

  AudioFeedbackService._internal();

  final Map<String, AudioPlayer> _players = {};
  bool _isEnabled = true;
  bool _isInitialized = false;

  /// Initialises audio players and preloads sound assets.
  ///
  /// Safe to call multiple times — subsequent calls are no-ops.
  Future<void> initialize() async {
    if (_isInitialized) return;

    try {
      _players['success'] = AudioPlayer();
      _players['error'] = AudioPlayer();
      _players['notify'] = AudioPlayer();

      for (final player in _players.values) {
        await player.setReleaseMode(ReleaseMode.stop);
        await player.setVolume(1.0);
      }

      await _players['success']?.setSource(AssetSource('audio/success.mp3'));
      await _players['error']?.setSource(AssetSource('audio/error.mp3'));
      await _players['notify']?.setSource(AssetSource('audio/notify.mp3'));

      _isInitialized = true;
    } catch (_) {
      // Without sound, the vibration and the message still answer a scan.
    }
  }

  /// Plays the success sound on a successful barcode scan.
  Future<void> playSuccess() async {
    await _playSound('success');
  }

  /// Plays the error sound on a scan error or invalid barcode.
  Future<void> playError() async {
    await _playSound('error');
  }

  /// Plays the notify sound for general notifications.
  Future<void> playNotify() async {
    await _playSound('notify');
  }

  Future<void> _playSound(String type) async {
    if (!_isEnabled || !_isInitialized) return;

    try {
      final player = _players[type];
      if (player == null) return;
      await player.stop();
      await player.resume();
    } catch (_) {
      // A scan is not held up by a sound that will not play.
    }
  }

  /// Enables or disables all audio feedback.
  void setEnabled(bool enabled) {
    _isEnabled = enabled;
  }

  /// Whether audio feedback is currently enabled.
  bool get isEnabled => _isEnabled;

  /// Disposes all audio players and resets initialisation state.
  Future<void> dispose() async {
    for (final player in _players.values) {
      await player.dispose();
    }
    _players.clear();
    _isInitialized = false;
  }

  /// Resets and re-initialises all audio players.
  Future<void> reset() async {
    await dispose();
    await initialize();
  }
}
