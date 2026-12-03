import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/services/session_service.dart';
import '../../domain/models/user_model.dart';

/// Provider pour SharedPreferences
final sharedPreferencesProvider = FutureProvider<SharedPreferences>((ref) {
  return SharedPreferences.getInstance();
});

/// Provider pour le service de session
final sessionServiceProvider = Provider<SessionService?>((ref) {
  final prefsAsync = ref.watch(sharedPreferencesProvider);
  return prefsAsync.when(
    data: SessionService.new,
    loading: () => null,
    error: (_, __) => null,
  );
});

/// Provider pour le repository d'authentification
final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository();
});

/// Provider pour le stream de l'état d'authentification Firebase
final authStateChangesProvider = StreamProvider<User?>((ref) {
  return ref.watch(authRepositoryProvider).authStateChanges;
});

/// Provider pour l'utilisateur actuellement connecté
final currentUserProvider = Provider<User?>((ref) {
  return ref.watch(authRepositoryProvider).currentUser;
});

/// Contrôleur pour gérer les opérations d'authentification
class AuthController extends StateNotifier<AsyncValue<UserModel?>> {
  AuthController(this._authRepository, this._sessionService)
      : super(const AsyncValue.loading()) {
    _initializeSession();
    // Session Firebase perdue en cours d'utilisation (mot de passe changé,
    // compte désactivé, jeton révoqué) : sans elle, toute requête Firestore est
    // refusée (« permission-denied »). On déconnecte proprement plutôt que de
    // laisser l'application ouverte sur un compte qui ne peut plus rien lire.
    _authSubscription = _authRepository.authStateChanges.listen((firebaseUser) {
      final appUser = state.valueOrNull;
      if (firebaseUser == null && appUser != null) {
        unawaited(signOut());
      }
    });
  }

  final AuthRepository _authRepository;
  final SessionService? _sessionService;
  StreamSubscription<User?>? _authSubscription;

  /// Délai maximal d'attente de la restauration de session Firebase Auth
  /// (asynchrone sur le web : IndexedDB).
  static const _authRestoreTimeout = Duration(seconds: 8);

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  /// Utilisateur Firebase Auth une fois la session restaurée (null si aucune).
  Future<User?> _restoredFirebaseUser() async {
    final current = _authRepository.currentUser;
    if (current != null) return current;
    try {
      return await _authRepository.authStateChanges.first.timeout(_authRestoreTimeout);
    } on TimeoutException {
      return _authRepository.currentUser;
    }
  }

  /// Initialiser la session au démarrage.
  /// Priorité :
  ///  1. Session SharedPreferences (rememberMe = true) → rapide, hors ligne
  ///  2. Firebase Auth currentUser (persiste nativement sur web via IndexedDB)
  ///     → permet de rester connecté après rechargement de page même sans rememberMe
  ///
  /// Dans les deux cas, la session n'est restaurée que si Firebase Auth a un
  /// utilisateur, et le même : une session SharedPreferences seule laissait
  /// l'application « connectée » alors que Firestore refusait toutes les
  /// lectures (`request.auth == null` → permission-denied).
  Future<void> _initializeSession() async {
    if (_sessionService == null) {
      // SharedPreferences pas encore disponible — sera relancé à sa disposition
      state = const AsyncValue.data(null);
      return;
    }

    final savedUser = await _sessionService.getSession();
    final firebaseUser = await _restoredFirebaseUser();

    // 1. Session sauvegardée (rememberMe), valable seulement avec la session
    //    Firebase du même compte (Firebase Auth reste disponible hors ligne).
    if (savedUser != null) {
      if (firebaseUser != null && firebaseUser.uid == savedUser.id) {
        state = AsyncValue.data(savedUser);
        unawaited(_verifyAccountStillActive(savedUser.id));
        return;
      }
      await _sessionService.clearSession();
    }

    // 2. Fallback : Firebase Auth a peut-être encore un utilisateur valide
    //    (cas typique : rechargement de page sur le web sans rememberMe)
    if (firebaseUser != null) {
      try {
        final profile = await _authRepository.getUserProfile(firebaseUser.uid);
        if (profile != null && profile.isActive) {
          state = AsyncValue.data(profile);
          return;
        }
      } catch (_) {
        // Profil inaccessible (hors ligne, etc.) → déconnecter proprement
      }
    }

    state = const AsyncValue.data(null);
  }

  /// Session restaurée hors ligne : vérifie en arrière-plan que le compte
  /// n'a pas été désactivé / supprimé depuis (T.39), sinon déconnecte.
  Future<void> _verifyAccountStillActive(String userId) async {
    try {
      final profile = await _authRepository.getUserProfile(userId);
      if (profile != null && !profile.isActive) await signOut();
    } catch (_) {
      // Hors ligne : on garde la session, vérification au prochain lancement
    }
  }

  /// Connexion avec email ou téléphone + mot de passe
  Future<void> signIn({
    required String identifier,
    required String password,
    bool rememberMe = false,
  }) async {
    state = const AsyncValue.loading();
    try {
      // Résoudre l'email : si contient @, c'est un email direct
      // Sinon, c'est un téléphone → chercher l'email associé
      final email = identifier.contains('@')
          ? identifier
          : await _authRepository.findEmailByPhone(identifier);

      final user = await _authRepository.signInWithEmailAndPassword(
        email: email,
        password: password,
      );

      if (_sessionService != null) {
        await _sessionService.saveSession(
          user: user,
          rememberMe: rememberMe,
        );
      }

      state = AsyncValue.data(user);
    } catch (e, stack) {
      state = AsyncValue.error(e, stack);
    }
  }

  /// Inscription avec email et mot de passe
  Future<void> signUp({
    required String email,
    required String password,
    String? firstName,
    String? lastName,
  }) async {
    state = const AsyncValue.loading();
    try {
      final user = await _authRepository.signUpWithEmailAndPassword(
        email: email,
        password: password,
        firstName: firstName,
        lastName: lastName,
      );
      state = AsyncValue.data(user);
    } catch (e, stack) {
      state = AsyncValue.error(e, stack);
    }
  }

  /// Déconnexion
  Future<void> signOut() async {
    state = const AsyncValue.loading();
    try {
      if (_sessionService != null) {
        await _sessionService.clearSession();
      }
      await _authRepository.signOut();
      state = const AsyncValue.data(null);
    } catch (e, stack) {
      state = AsyncValue.error(e, stack);
    }
  }

  /// Réinitialisation du mot de passe
  Future<void> resetPassword(String email) async {
    try {
      await _authRepository.resetPassword(email);
    } catch (e, stack) {
      state = AsyncValue.error(e, stack);
      rethrow;
    }
  }
}

/// Provider pour le contrôleur d'authentification
final authControllerProvider =
    StateNotifierProvider<AuthController, AsyncValue<UserModel?>>((ref) {
  return AuthController(
    ref.watch(authRepositoryProvider),
    ref.watch(sessionServiceProvider),
  );
});
