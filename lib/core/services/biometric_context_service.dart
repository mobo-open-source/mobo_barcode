/// Singleton service that tracks account operations to suppress biometric
/// prompts during login, logout, and account-switch flows.
class BiometricContextService {
  static final BiometricContextService _instance =
      BiometricContextService._internal();

  factory BiometricContextService() => _instance;

  BiometricContextService._internal();

  bool _isAccountOperation = false;
  DateTime? _lastAccountOperationTime;
  final List<String> _activeOperations = [];
  static const Duration _accountOperationGracePeriod = Duration(seconds: 3);

  /// Whether an account operation is currently in progress.
  bool get isAccountOperation => _isAccountOperation;

  /// A read-only view of currently active operation names.
  List<String> get activeOperations => List.unmodifiable(_activeOperations);

  /// Returns true if biometric authentication should be skipped, either
  /// because an account operation is active or its grace period is still
  /// running.
  bool get shouldSkipBiometric {
    if (_isAccountOperation) return true;

    if (_lastAccountOperationTime != null) {
      final timeSinceOperation =
          DateTime.now().difference(_lastAccountOperationTime!);
      if (timeSinceOperation < _accountOperationGracePeriod) return true;
    }

    return false;
  }

  /// Marks the start of an account operation identified by [operation].
  void startAccountOperation(String operation) {
    _activeOperations.add(operation);
    _isAccountOperation = true;
    _lastAccountOperationTime = DateTime.now();
  }

  /// Marks the end of the account operation identified by [operation].
  void endAccountOperation(String operation) {
    _activeOperations.remove(operation);
    _isAccountOperation = _activeOperations.isNotEmpty;
    _lastAccountOperationTime = DateTime.now();
  }

  /// Clears all active operations and resets the grace-period timer.
  void reset() {
    _isAccountOperation = false;
    _lastAccountOperationTime = null;
    _activeOperations.clear();
  }
}
