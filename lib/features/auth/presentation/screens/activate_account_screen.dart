import 'package:flutter/material.dart';
import 'package:familycare/core/constants/app_colors.dart';
import 'package:familycare/core/constants/app_config.dart';
import 'package:familycare/features/auth/presentation/widgets/password_validator_helper.dart';
import 'package:familycare/models/family_member_model.dart';
import 'package:familycare/screens/home_screen.dart';
import 'package:familycare/services/auth_service.dart';
import 'package:familycare/widgets/family_care_logo.dart';

class ActivateAccountScreen extends StatefulWidget {
  const ActivateAccountScreen({super.key});

  @override
  State<ActivateAccountScreen> createState() => _ActivateAccountScreenState();
}

class _ActivateAccountScreenState extends State<ActivateAccountScreen> {
  final _identifierCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  int _step = 0; // 0 = identifier, 1 = 6-digit code, 2 = set password
  bool _isLoading = false;
  bool _obscurePassword = true;
  String? _errorMsg;
  String? _infoMsg;

  @override
  void dispose() {
    _identifierCtrl.dispose();
    _codeCtrl.dispose();
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleStart() async {
    final id = _identifierCtrl.text.trim();
    final isEmail = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(id);
    if (!isEmail && !FamilyMemberModel.isValidPhone(id)) {
      setState(() => _errorMsg = 'Enter a valid email or mobile number.');
      return;
    }
    setState(() {
      _isLoading = true;
      _errorMsg = null;
      _infoMsg = null;
    });
    try {
      final res = await AuthService.startInviteActivation(id);
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _step = 1;
        _infoMsg = res['message']?.toString() ??
            'Enter the ${AppConfig.otpLength}-digit invite code.';
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceFirst('AuthException: ', '');
      setState(() {
        _isLoading = false;
        _errorMsg = msg;
      });
    }
  }

  Future<void> _handleVerify() async {
    final code = _codeCtrl.text.trim();
    if (code.length != AppConfig.otpLength) {
      setState(
        () => _errorMsg = 'Enter the ${AppConfig.otpLength}-digit invite code.',
      );
      return;
    }
    setState(() {
      _isLoading = true;
      _errorMsg = null;
    });
    try {
      await AuthService.verifyInviteCode(_identifierCtrl.text.trim(), code);
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _step = 2;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMsg = e.toString().replaceFirst('AuthException: ', '');
      });
    }
  }

  Future<void> _handleComplete() async {
    final pwd = _passwordCtrl.text;
    final confirm = _confirmCtrl.text;
    final pwdErr = PasswordValidatorHelper.validatePassword(pwd);
    if (pwdErr != null) {
      setState(() => _errorMsg = pwdErr);
      return;
    }
    if (pwd != confirm) {
      setState(() => _errorMsg = 'Passwords do not match.');
      return;
    }
    setState(() {
      _isLoading = true;
      _errorMsg = null;
    });
    try {
      await AuthService.completeInviteActivation(
        identifier: _identifierCtrl.text.trim(),
        code: _codeCtrl.text.trim(),
        password: pwd,
      );
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const HomeScreen()),
        (_) => false,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMsg = e.toString().replaceFirst('AuthException: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.darkBg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          onPressed: () {
            if (_step > 0) {
              setState(() {
                _step -= 1;
                _errorMsg = null;
              });
            } else {
              Navigator.pop(context);
            }
          },
        ),
        title: const Text(
          'Activate Family Account',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: FamilyCareLogo(size: 58)),
              const SizedBox(height: 20),
              Text(
                _step == 0
                    ? 'Enter your invited email or mobile'
                    : (_step == 1
                        ? 'Enter 6-digit invite code'
                        : 'Set your password'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              if (_infoMsg != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _infoMsg!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.secondaryTeal,
                      fontSize: 13,
                    ),
                  ),
                ),
              if (_errorMsg != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.danger.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    _errorMsg!,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              const SizedBox(height: 8),
              if (_step == 0) ...[
                TextField(
                  controller: _identifierCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Email or mobile number',
                    hintText: 'mom@email.com or +91 98765 43210',
                    labelStyle: const TextStyle(color: Colors.white70),
                    hintStyle: const TextStyle(color: Colors.white38),
                    filled: true,
                    fillColor: AppColors.darkCard,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _isLoading ? null : _handleStart,
                  child: _isLoading
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text('Continue'),
                ),
              ] else if (_step == 1) ...[
                TextField(
                  controller: _codeCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: AppConfig.otpLength,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    letterSpacing: 6,
                  ),
                  textAlign: TextAlign.center,
                  decoration: InputDecoration(
                    labelText: '6-digit invite code',
                    labelStyle: const TextStyle(color: Colors.white70),
                    filled: true,
                    fillColor: AppColors.darkCard,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryBlue,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _isLoading ? null : _handleVerify,
                  child: _isLoading
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text('Verify Code'),
                ),
              ] else ...[
                TextField(
                  controller: _passwordCtrl,
                  obscureText: _obscurePassword,
                  style: const TextStyle(color: Colors.white),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: 'New Password',
                    labelStyle: const TextStyle(color: Colors.white70),
                    filled: true,
                    fillColor: AppColors.darkCard,
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePassword
                            ? Icons.visibility_off
                            : Icons.visibility,
                        color: Colors.white54,
                      ),
                      onPressed: () => setState(
                        () => _obscurePassword = !_obscurePassword,
                      ),
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Builder(
                  builder: (_) {
                    final info = PasswordValidatorHelper.getStrengthInfo(
                      _passwordCtrl.text,
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinearProgressIndicator(
                          value: info.score,
                          color: info.color,
                          backgroundColor: Colors.white12,
                          minHeight: 5,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          info.label,
                          style: TextStyle(color: info.color, fontSize: 12),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _confirmCtrl,
                  obscureText: _obscurePassword,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: 'Confirm Password',
                    labelStyle: const TextStyle(color: Colors.white70),
                    filled: true,
                    fillColor: AppColors.darkCard,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.secondaryTeal,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(50),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _isLoading ? null : _handleComplete,
                  child: _isLoading
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text('Activate & Sign In'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
