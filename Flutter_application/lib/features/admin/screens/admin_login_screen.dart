import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';

class AdminLoginScreen extends ConsumerStatefulWidget {
  const AdminLoginScreen({super.key});
  @override
  ConsumerState<AdminLoginScreen> createState() => _AdminLoginScreenState();
}

class _AdminLoginScreenState extends ConsumerState<AdminLoginScreen> {
  final _employeeIdController = TextEditingController();
  final _passwordController = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _employeeIdController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _onLogin() async {
    final employeeId = _employeeIdController.text.trim();
    final password = _passwordController.text;
    if (employeeId.isEmpty || password.isEmpty) {
      setState(() => _validationError = 'Enter your employee ID and password');
      return;
    }
    setState(() => _validationError = null);
    final settings = await ref.read(appSettingsProvider.future);
    ref.read(apiClientProvider).baseUrl = settings.backendBaseUrl;
    try {
      await ref
          .read(adminSessionControllerProvider.notifier)
          .login(employeeId, password);
    } finally {
      _passwordController.clear();
    }
    if (!mounted) return;
    if (ref.read(adminSessionControllerProvider).isLoggedIn) {
      context.go('/admin/users');
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(adminSessionControllerProvider);
    ref.listen(adminSessionControllerProvider, (prev, next) {
      if (next.isLoggedIn && !(prev?.isLoggedIn ?? false)) {
        context.go('/admin/users');
      }
    });
    final error = _validationError ?? session.message;
    return Scaffold(
      appBar: AppBar(title: const Text('Admin sign in')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: MediaQuery.of(context).size.height - 48,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.admin_panel_settings, size: 64),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _employeeIdController,
                      decoration: const InputDecoration(
                        labelText: 'Employee ID',
                        border: OutlineInputBorder(),
                      ),
                      textInputAction: TextInputAction.next,
                      enabled: !session.busy,
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _passwordController,
                      decoration: const InputDecoration(
                        labelText: 'Password',
                        border: OutlineInputBorder(),
                      ),
                      obscureText: true,
                      enabled: !session.busy,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _onLogin(),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(error,
                          key: const Key('admin-login-error'),
                          style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: session.busy ? null : _onLogin,
                      child: session.busy
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('Sign in'),
                    ),
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: session.busy ? null : () => context.go('/'),
                      child: const Text('Back to operator sign-in'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
