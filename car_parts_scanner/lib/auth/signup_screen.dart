import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth_gate.dart';
import 'verify_email_screen.dart';
import '../marketplace/marketplace_service.dart';
import '../core/theme/app_spacing.dart';
import '../core/theme/app_typography.dart';
import '../core/theme/app_shadows.dart';
import '../core/motion/motion_tappable.dart';
import 'package:car_parts_scanner/core/theme/app_colors.dart';
import 'widgets/google_sign_in_button.dart';
import 'widgets/apple_sign_in_button.dart';


class SignupScreen extends StatefulWidget {
  final String role;
  const SignupScreen({super.key, this.role = 'customer'});

  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _loading = false;
  bool _googleLoading = false;
  bool _appleLoading = false;
  DateTime? _lastGoogleTap;
  DateTime? _lastAppleTap;
  bool _obscurePass = true;
  bool _obscureConfirm = true;
  StreamSubscription<AuthState>? _authSub;

  @override
  void initState() {
    super.initState();
    _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((data) {
      if (data.event == AuthChangeEvent.signedIn && mounted) {
        // Only auto-pop for OAuth authentication (Google/Apple), not during email/password registration
        if (_googleLoading || _appleLoading) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      }
    });
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Color get _accentColor => widget.role == 'rider' ? AppColors.accent : AppColors.accent;

  Future<void> _signup() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _loading = true);

    try {
      // Prevent AuthGate from reacting to the automatic signedIn event
      // that Supabase fires immediately after signUp(). Without this,
      // the user would bypass the email verification screen.
      AuthGate.suppressNextSignIn();

      final response = await Supabase.instance.client.auth.signUp(
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text,
        data: {
          'full_name': _nameCtrl.text.trim(),
          'role': widget.role,
        },
        emailRedirectTo: 'omnidrive://login-callback',
      );

      if (!mounted) return;

      // If email is pre-confirmed or autoconfirmed, proceed directly
      if (response.user?.emailConfirmedAt != null) {
        Navigator.of(context).popUntil((route) => route.isFirst);
        return;
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => VerifyEmailScreen(
            email: _emailCtrl.text.trim(),
            password: _passCtrl.text,
          ),
        ),
      );
    } on AuthException catch (e) {
      if (!mounted) return;
      String msg = e.message;
      if (msg.contains('already registered') || msg.contains('already been registered')) {
        msg = 'An account with this email already exists. Try logging in.';
      }
      _showError(msg);
    } catch (e) {
      _showError('Connection error. Check your internet and try again.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _signInWithGoogle() async {
    final now = DateTime.now();
    if (_lastGoogleTap != null && now.difference(_lastGoogleTap!) < Duration(seconds: 2)) return;
    _lastGoogleTap = now;
    FocusScope.of(context).unfocus();
    setState(() => _googleLoading = true);
    try {
      final launched = await MarketplaceService.signInWithGoogle(
        intendedRole: widget.role,
      );
      if (!launched && mounted) {
        _showError('Unable to launch browser for Google Sign-In.');
      }
    } on AuthException catch (e) {
      if (!mounted) return;
      _showError('Google Sign-Up Failed: ${e.message}');
    } catch (_) {
      if (!mounted) return;
      _showError('Could not complete Google authentication. Please try again.');
    } finally {
      if (mounted) setState(() => _googleLoading = false);
    }
  }

  Future<void> _signInWithApple() async {
    final now = DateTime.now();
    if (_lastAppleTap != null && now.difference(_lastAppleTap!) < Duration(seconds: 2)) return;
    _lastAppleTap = now;
    FocusScope.of(context).unfocus();
    setState(() => _appleLoading = true);
    try {
      final launched = await MarketplaceService.signInWithApple(
        intendedRole: widget.role,
      );
      if (!launched && mounted) {
        _showError('Unable to launch browser for Apple Sign-In.');
      }
    } on AuthException catch (e) {
      if (!mounted) return;
      _showError('Apple Sign-Up Failed: ${e.message}');
    } catch (_) {
      if (!mounted) return;
      _showError('Could not complete Apple authentication. Please try again.');
    } finally {
      if (mounted) setState(() => _appleLoading = false);
    }
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: AppTypography.body.copyWith(color: AppColors.textPrimary)),
      backgroundColor: AppColors.errorFill,
      behavior: SnackBarBehavior.floating,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.xl),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.arrow_back_ios_new_rounded,
                      color: AppColors.textSecondary, size: 20),
                  padding: EdgeInsets.zero,
                  constraints: BoxConstraints(),
                ),
                SizedBox(height: 24),

                Text(widget.role == 'rider' ? 'Rider Sign Up' : 'Create Account',
                    style: AppTypography.display.copyWith(fontSize: 28)),
                SizedBox(height: 6),
                Text("You'll receive a verification email",
                    style: AppTypography.body.copyWith(color: AppColors.textMuted)),

                SizedBox(height: 40),

                // Full Name
                _FieldLabel('Full Name'),
                SizedBox(height: 8),
                _Field(
                  controller: _nameCtrl,
                  hint: 'Ammar Akbar',
                  textCapitalization: TextCapitalization.words,
                  accentColor: _accentColor,
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) return 'Name is required';
                    if (v.trim().length < 2) return 'Name is too short';
                    return null;
                  },
                ),

                SizedBox(height: 20),

                // Email
                _FieldLabel('Email'),
                SizedBox(height: 8),
                _Field(
                  controller: _emailCtrl,
                  hint: 'you@example.com',
                  keyboardType: TextInputType.emailAddress,
                  accentColor: _accentColor,
                  validator: (v) {
                    if (v == null || v.isEmpty) return 'Email is required';
                    if (!v.contains('@') || !v.contains('.')) {
                      return 'Enter a valid email';
                    }
                    return null;
                  },
                ),

                SizedBox(height: 20),

                // Password
                _FieldLabel('Password'),
                SizedBox(height: 8),
                _Field(
                  controller: _passCtrl,
                  hint: 'Minimum 8 characters',
                  obscureText: _obscurePass,
                  accentColor: _accentColor,
                  suffixIcon: IconButton(
                    icon: Icon(
                        _obscurePass
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        color: AppColors.textMuted, size: 20),
                    onPressed: () => setState(() => _obscurePass = !_obscurePass),
                  ),
                  validator: (v) {
                    if (v == null || v.isEmpty) return 'Password is required';
                    if (v.length < 8) return 'At least 8 characters';
                    return null;
                  },
                ),

                SizedBox(height: 20),

                // Confirm Password
                _FieldLabel('Confirm Password'),
                SizedBox(height: 8),
                _Field(
                  controller: _confirmCtrl,
                  hint: 'Repeat your password',
                  obscureText: _obscureConfirm,
                  accentColor: _accentColor,
                  suffixIcon: IconButton(
                    icon: Icon(
                        _obscureConfirm
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        color: AppColors.textMuted, size: 20),
                    onPressed: () => setState(() => _obscureConfirm = !_obscureConfirm),
                  ),
                  validator: (v) {
                    if (v != _passCtrl.text) return 'Passwords do not match';
                    return null;
                  },
                ),

                SizedBox(height: 32),

                // Submit
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: TappableScale(
                    onTap: (_loading || _googleLoading || _appleLoading) ? null : _signup,
                    child: Container(
                      decoration: BoxDecoration(
                        color: _accentColor,
                        borderRadius: BorderRadius.circular(AppSpacing.rLg),
                        boxShadow: AppShadows.raised,
                      ),
                      child: Center(
                        child: _loading
                            ? SizedBox(
                                width: 22, height: 22,
                                child: CircularProgressIndicator(
                                    color: AppColors.onAccent, strokeWidth: 2.5))
                            : Text('Create Account',
                                style: AppTypography.label.copyWith(
                                    fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.onAccent)),
                      ),
                    ),
                  ),
                ),

                if (widget.role != 'vendor') ...[
                  const SizedBox(height: 24),
                  const AuthDivider(),
                  const SizedBox(height: 20),

                  GoogleSignInButton(
                    onPressed: _loading || _googleLoading || _appleLoading ? null : _signInWithGoogle,
                    isLoading: _googleLoading,
                    label: 'Sign up with Google',
                  ),
                  if (defaultTargetPlatform == TargetPlatform.iOS) ...[
                    const SizedBox(height: 12),
                    AppleSignInButton(
                      onPressed: _loading || _googleLoading || _appleLoading ? null : _signInWithApple,
                      isLoading: _appleLoading,
                      label: 'Sign up with Apple',
                    ),
                  ],
                ],

                const SizedBox(height: 24),
                Center(
                  child: GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Text('Already have an account? Log In',
                        style: AppTypography.body.copyWith(color: _accentColor, fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);
  @override
  Widget build(BuildContext context) => Text(text,
      style: AppTypography.label.copyWith(color: AppColors.textSecondary));
}

class _Field extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final bool obscureText;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final Widget? suffixIcon;
  final String? Function(String?)? validator;
  final Color accentColor;

  const _Field({
    required this.controller,
    required this.hint,
    required this.accentColor,
    this.obscureText = false,
    this.keyboardType,
    this.textCapitalization = TextCapitalization.none,
    this.suffixIcon,
    this.validator,
  });

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
      validator: validator,
      style: AppTypography.body.copyWith(color: AppColors.textPrimary),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: AppTypography.body.copyWith(color: AppColors.textMuted),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: AppColors.surface,
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppSpacing.rLg),
            borderSide: BorderSide(color: AppColors.border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppSpacing.rLg),
            borderSide: BorderSide(color: AppColors.border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppSpacing.rLg),
            borderSide: BorderSide(color: accentColor, width: 1.5)),
        errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppSpacing.rLg),
            borderSide: BorderSide(color: AppColors.error)),
        focusedErrorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppSpacing.rLg),
            borderSide: BorderSide(color: AppColors.error)),
      ),
    );
  }
}
