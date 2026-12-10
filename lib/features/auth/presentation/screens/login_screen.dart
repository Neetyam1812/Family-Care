import 'dart:async';
import 'dart:io' show SocketException;
import 'package:flutter/material.dart';
import 'package:familycare/core/constants/app_colors.dart';
import 'package:familycare/core/utils/device_utils.dart';
import 'package:familycare/screens/home_screen.dart';
import 'package:familycare/services/auth_service.dart';
import 'package:familycare/widgets/family_care_logo.dart';
import 'package:familycare/features/auth/presentation/screens/forgot_password_screen.dart';
import 'package:familycare/features/auth/presentation/screens/activate_account_screen.dart';
import 'package:familycare/features/auth/presentation/widgets/password_validator_helper.dart';
import 'package:familycare/models/family_member_model.dart';

class LoginScreen extends StatefulWidget {
  final bool initialIsSignUp;
  final String? initialMessage;

  const LoginScreen({
    super.key,
    this.initialIsSignUp = false,
    this.initialMessage,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  late bool _isSignUp;

  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _obscurePassword = true;
  bool _obscureConfirmPassword = true;
  bool _rememberMe = true;
  bool _isLoading = false;
  AutovalidateMode _autoValidateMode = AutovalidateMode.disabled;
  String _selectedRole = 'FAMILY_ADMIN';

  final List<Map<String, String>> _roles = [
    {'id': 'FAMILY_ADMIN', 'label': 'Admin / Parent'},
    {'id': 'FAMILY_MEMBER', 'label': 'Family Member'},
    {'id': 'CAREGIVER', 'label': 'Assigned Caregiver'},
  ];

  @override
  void initState() {
    super.initState();
    _isSignUp = widget.initialIsSignUp;
    _initializeFormState();

    if (widget.initialMessage != null && widget.initialMessage!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(widget.initialMessage!),
            backgroundColor: AppColors.warning,
          ),
        );
      });
    }
  }

  Future<void> _initializeFormState() async {
    if (!widget.initialIsSignUp) {
      final hasAccount = await AuthService.hasExistingAccount();
      if (!hasAccount && mounted) {
        setState(() => _isSignUp = true);
      }
    }
    await _loadRememberedEmail();
  }

  Future<void> _loadRememberedEmail() async {
    final remembered = await AuthService.getRememberedEmail();
    if (remembered != null && remembered.isNotEmpty && mounted) {
      _emailController.text = remembered;
    }
  }

  double _calculatePasswordStrength(String pass) {
    return PasswordValidatorHelper.calculateStrength(pass);
  }

  String _formatErrorMessage(Object error) {
    if (error is AuthException) {
      return error.message;
    }
    if (error is TimeoutException) {
      return 'Connection timed out, please try again';
    }
    if (error is SocketException) {
      return 'Cannot reach server, check your connection';
    }
    final msg = error.toString().toLowerCase();
    if (msg.contains('timed out')) {
      return 'Connection timed out, please try again';
    }
    if (msg.contains('socket') ||
        msg.contains('failed host lookup') ||
        msg.contains('connection refused') ||
        msg.contains('cannot reach server')) {
      return 'Cannot reach server, check your connection';
    }
    return 'Authentication failed. Please try again.';
  }

  Future<void> _performAnimatedTransition({required String targetName}) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.85),
      builder: (ctx) =>
          _AuthProgressDialog(userName: targetName, isSignUp: _isSignUp),
    );

    await Future.delayed(const Duration(milliseconds: 900));

    if (mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 550),
          pageBuilder: (context, anim, secondaryAnimation) =>
              const HomeScreen(),
          transitionsBuilder: (context, anim, secondaryAnimation, child) {
            return FadeTransition(
              opacity: CurvedAnimation(parent: anim, curve: Curves.easeInOut),
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.96, end: 1.0).animate(
                  CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
                ),
                child: child,
              ),
            );
          },
        ),
      );
    }
  }

  Future<void> _handleAuth() async {
    if (_isLoading) return;

    setState(() => _autoValidateMode = AutovalidateMode.onUserInteraction);

    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() => _isLoading = true);
    DeviceUtils.hapticLight();

    final email = _emailController.text.trim();
    final name = _isSignUp
        ? _nameController.text.trim()
        : AuthService.formatNameFromEmail(email);

    try {
      if (_isSignUp) {
        await AuthService.register(
          name: name,
          email: email,
          password: _passwordController.text,
          role: _selectedRole,
        );

        if (mounted) {
          setState(() {
            _isLoading = false;
            _isSignUp = false;
            _passwordController.clear();
            _confirmPasswordController.clear();
            _autoValidateMode = AutovalidateMode.disabled;
          });

          final confirmationMsg =
              AuthService.lastRegistrationRequiresConfirmation
              ? 'Account created! Please check your email to verify your address before logging in.'
              : 'Account created! Please log in.';

          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(confirmationMsg),
              backgroundColor: AppColors.success,
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 4),
            ),
          );
        }
        return;
      } else {
        await AuthService.login(
          email: email,
          password: _passwordController.text,
          rememberMe: _rememberMe,
        );

        if (mounted) {
          setState(() => _isLoading = false);
          final user = await AuthService.getUserModel();
          final displayName = user.name.isNotEmpty
              ? user.name
              : (name.isNotEmpty ? name : 'Family Member');
          await _performAnimatedTransition(targetName: displayName);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        final userMessage = _formatErrorMessage(e);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(userMessage),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strength = _calculatePasswordStrength(_passwordController.text);
    Color strengthColor = AppColors.danger;
    String strengthText = 'Weak';
    if (strength > 0.7) {
      strengthColor = AppColors.success;
      strengthText = 'Strong (Vault Ready)';
    } else if (strength > 0.4) {
      strengthColor = AppColors.warning;
      strengthText = 'Medium';
    }

    return Scaffold(
      backgroundColor: AppColors.darkBg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: 24.0,
              vertical: 16.0,
            ),
            child: Form(
              key: _formKey,
              autovalidateMode: _autoValidateMode,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: FamilyCareLogo(size: 78)),
                  const SizedBox(height: 18),

                  // Mode Toggle (Sign In / Create Vault)
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onTap: _isLoading
                                ? null
                                : () {
                                    DeviceUtils.hapticLight();
                                    setState(() {
                                      _isSignUp = false;
                                      _autoValidateMode =
                                          AutovalidateMode.disabled;
                                    });
                                  },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              decoration: BoxDecoration(
                                color: !_isSignUp
                                    ? AppColors.primaryBlue
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Center(
                                child: Text(
                                  'Sign In',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: !_isSignUp
                                        ? Colors.white
                                        : Colors.white60,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: GestureDetector(
                            onTap: _isLoading
                                ? null
                                : () {
                                    DeviceUtils.hapticLight();
                                    setState(() {
                                      _isSignUp = true;
                                      _autoValidateMode =
                                          AutovalidateMode.disabled;
                                    });
                                  },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              decoration: BoxDecoration(
                                color: _isSignUp
                                    ? AppColors.primaryBlue
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Center(
                                child: Text(
                                  'Create Vault',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: _isSignUp
                                        ? Colors.white
                                        : Colors.white60,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  Text(
                    _isSignUp ? 'Create Family Vault' : 'Welcome to FamilyCare',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _isSignUp
                        ? 'Set up synchronized health telemetry for your household'
                        : 'Secure multi-generational health & medication vault',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                  ),

                  const SizedBox(height: 22),

                  // Role Selector ONLY on Sign Up form
                  if (_isSignUp) ...[
                    const Text(
                      'Select Your Role',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      initialValue: _roles.any((r) => r['id'] == _selectedRole)
                          ? _selectedRole
                          : _roles.first['id']!,
                      isExpanded: true,
                      dropdownColor: const Color(0xFF131B2E),
                      style: const TextStyle(color: Colors.white),
                      decoration: _buildInputDecoration(
                        '',
                        Icons.admin_panel_settings_outlined,
                      ),
                      items: _roles.map((r) {
                        return DropdownMenuItem(
                          value: r['id']!,
                          child: Text(
                            r['label']!,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: _isLoading
                          ? null
                          : (val) => setState(
                              () => _selectedRole = val ?? 'FAMILY_ADMIN',
                            ),
                    ),
                    const SizedBox(height: 14),

                    // Full Name (>= 2 chars)
                    const Text(
                      'Full Name',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextFormField(
                      controller: _nameController,
                      enabled: !_isLoading,
                      textInputAction: TextInputAction.next,
                      style: const TextStyle(color: Colors.white),
                      decoration: _buildInputDecoration(
                        'e.g. Sarah Johnson',
                        Icons.person_outline_rounded,
                      ),
                      validator: (val) {
                        if (val == null || val.trim().isEmpty) {
                          return 'Full Name is required';
                        }
                        if (val.trim().length < 2) {
                          return 'Full Name must be at least 2 characters';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                  ],

                  // Email or Mobile Number
                  Text(
                    _isSignUp ? 'Email Address' : 'Email or mobile number',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _emailController,
                    enabled: !_isLoading,
                    keyboardType: _isSignUp
                        ? TextInputType.emailAddress
                        : TextInputType.text,
                    textInputAction: TextInputAction.next,
                    style: const TextStyle(color: Colors.white),
                    decoration: _buildInputDecoration(
                      _isSignUp
                          ? 'name@familycare.health'
                          : 'name@email.com or +91 98765 43210',
                      Icons.mail_outline_rounded,
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return _isSignUp
                            ? 'Email is required'
                            : 'Email or mobile number is required';
                      }
                      final trimmed = val.trim();
                      final emailRegex = RegExp(
                        r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
                      );
                      if (_isSignUp) {
                        if (!emailRegex.hasMatch(trimmed)) {
                          return 'Please enter a valid email address';
                        }
                        return null;
                      }
                      if (!emailRegex.hasMatch(trimmed) &&
                          !FamilyMemberModel.isValidPhone(trimmed)) {
                        return 'Enter a valid email or mobile number';
                      }
                      return null;
                    },
                  ),

                  const SizedBox(height: 14),

                  // Password
                  const Text(
                    'Master Password',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _passwordController,
                    enabled: !_isLoading,
                    obscureText: _obscurePassword,
                    textInputAction: _isSignUp
                        ? TextInputAction.next
                        : TextInputAction.done,
                    onFieldSubmitted: _isSignUp ? null : (_) => _handleAuth(),
                    style: const TextStyle(color: Colors.white),
                    onChanged: (_) => setState(() {}),
                    decoration:
                        _buildInputDecoration(
                          'Enter password',
                          Icons.lock_outline_rounded,
                        ).copyWith(
                          suffixIcon: IconButton(
                            icon: Icon(
                              _obscurePassword
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              color: Colors.white60,
                            ),
                            onPressed: () => setState(
                              () => _obscurePassword = !_obscurePassword,
                            ),
                          ),
                        ),
                    validator: (val) {
                      if (_isSignUp) {
                        return PasswordValidatorHelper.validatePassword(val);
                      }
                      if (val == null || val.isEmpty) {
                        return 'Password is required';
                      }
                      return null;
                    },
                  ),

                  // Password Strength Meter (Sign Up only)
                  if (_isSignUp && _passwordController.text.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: strength,
                              backgroundColor: Colors.white12,
                              valueColor: AlwaysStoppedAnimation(strengthColor),
                              minHeight: 5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          strengthText,
                          style: TextStyle(
                            fontSize: 12,
                            color: strengthColor,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ],

                  // Confirm Password (Sign Up only)
                  if (_isSignUp) ...[
                    const SizedBox(height: 14),
                    const Text(
                      'Confirm Password',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextFormField(
                      controller: _confirmPasswordController,
                      enabled: !_isLoading,
                      obscureText: _obscureConfirmPassword,
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _handleAuth(),
                      style: const TextStyle(color: Colors.white),
                      decoration:
                          _buildInputDecoration(
                            'Re-enter password',
                            Icons.lock_clock_outlined,
                          ).copyWith(
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscureConfirmPassword
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                color: Colors.white60,
                              ),
                              onPressed: () => setState(
                                () => _obscureConfirmPassword =
                                    !_obscureConfirmPassword,
                              ),
                            ),
                          ),
                      validator: (val) {
                        if (val == null || val.isEmpty) {
                          return 'Please confirm your password';
                        }
                        if (val != _passwordController.text) {
                          return 'Passwords do not match';
                        }
                        return null;
                      },
                    ),
                  ],

                  const SizedBox(height: 10),

                  // Remember Device & Forgot Password (Sign In only)
                  if (!_isSignUp) ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                height: 24,
                                width: 24,
                                child: Checkbox(
                                  value: _rememberMe,
                                  activeColor: AppColors.secondaryTeal,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: _isLoading
                                      ? null
                                      : (val) => setState(
                                          () => _rememberMe = val ?? true,
                                        ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Flexible(
                                child: Text(
                                  'Remember device',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: _isLoading
                              ? null
                              : () async {
                                  DeviceUtils.hapticLight();
                                  final returnedEmail =
                                      await Navigator.of(context).push<String>(
                                    MaterialPageRoute(
                                      builder: (_) => ForgotPasswordScreen(
                                        initialEmail:
                                            _emailController.text.trim(),
                                      ),
                                    ),
                                  );
                                  if (returnedEmail != null &&
                                      returnedEmail.isNotEmpty &&
                                      mounted) {
                                    setState(() {
                                      _emailController.text = returnedEmail;
                                      _isSignUp = false;
                                    });
                                  }
                                },
                          child: const Text(
                            'Forgot?',
                            style: TextStyle(
                              color: AppColors.secondaryTeal,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],

                  const SizedBox(height: 14),

                  // Primary Submit Button
                  SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primaryBlue,
                        foregroundColor: Colors.white,
                        elevation: 4,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: _isLoading ? null : _handleAuth,
                      child: _isLoading
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                              : Text(
                                  _isSignUp
                                      ? 'Create Family Account'
                                      : 'Sign In to Health Vault',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                    ),
                  ),
                  if (!_isSignUp) ...[
                    const SizedBox(height: 10),
                    Center(
                      child: TextButton(
                        onPressed: _isLoading
                            ? null
                            : () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const ActivateAccountScreen(),
                                  ),
                                );
                              },
                        child: const Text(
                          'Invited by your family? Activate account',
                          style: TextStyle(
                            color: AppColors.secondaryTeal,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],

                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _buildInputDecoration(String hint, IconData icon) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: Colors.white30, fontSize: 13),
      prefixIcon: Icon(icon, color: AppColors.secondaryTeal, size: 20),
      filled: true,
      fillColor: const Color(0xFF131B2E),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Colors.white12),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.primaryBlue, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.danger, width: 1.5),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: AppColors.danger, width: 1.5),
      ),
    );
  }
}

class _AuthProgressDialog extends StatefulWidget {
  final String userName;
  final bool isSignUp;

  const _AuthProgressDialog({required this.userName, required this.isSignUp});

  @override
  State<_AuthProgressDialog> createState() => _AuthProgressDialogState();
}

class _AuthProgressDialogState extends State<_AuthProgressDialog>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  int _step = 0;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);

    Future.delayed(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _step = 1);
    });
    Future.delayed(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _step = 2);
    });
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 290,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 26),
          decoration: BoxDecoration(
            color: const Color(0xFF131B2E),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: const Color(0xFF2563EB).withValues(alpha: 0.3),
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF2563EB).withValues(alpha: 0.2),
                blurRadius: 28,
                spreadRadius: 2,
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _pulseController,
                builder: (context, _) => FamilyCareLogo(
                  size: 64,
                  pulseValue: _pulseController.value,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                widget.isSignUp
                    ? 'Creating Care Vault...'
                    : 'Accessing Health Vault...',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 14),
              _buildStepRow(isDone: _step >= 0, label: 'Credentials Verified'),
              const SizedBox(height: 8),
              _buildStepRow(
                isDone: _step >= 1,
                label: '256-Bit Vault Unlocked',
              ),
              const SizedBox(height: 8),
              _buildStepRow(
                isDone: _step >= 2,
                label: 'Welcome, ${widget.userName.split(' ').first}!',
                isHighlight: true,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepRow({
    required bool isDone,
    required String label,
    bool isHighlight = false,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isDone
                ? (isHighlight ? const Color(0xFF60A5FA) : AppColors.success)
                : Colors.white24,
          ),
          child: Icon(
            isDone ? Icons.check : Icons.more_horiz,
            size: 10,
            color: isDone ? Colors.black : Colors.white,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: TextStyle(
            color: isDone
                ? (isHighlight ? const Color(0xFF60A5FA) : Colors.white)
                : Colors.white54,
            fontSize: 12,
            fontWeight: isDone ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ],
    );
  }
}
