
import 'package:flutter/material.dart';
import '../core/api_client.dart';
import '../core/theme.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _email = TextEditingController();
  final _otp = TextEditingController();
  final _password = TextEditingController();
  final _confirmPassword = TextEditingController();

  bool _loading = false;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;

  int _step = 0;
  String? _message;
  String? _error;
  String? _resetToken;

  @override
  void dispose() {
    _email.dispose();
    _otp.dispose();
    _password.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  void _showError(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _message = null;
    });
  }

  Future<void> _sendOTP() async {
    final email = _email.text.trim();

    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
        .hasMatch(email)) {
      _showError('Enter a valid email address.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _message = null;
    });

    try {
      final result = await ApiClient.instance.post(
        '/password/forgot',
        auth: false,
        body: {'email': email},
      );

      if (!mounted) return;

      setState(() {
        _step = 1;
        _message = 'If the account exists, a verification code '
            'has been sent to your email.';
      });
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError('Unable to send verification code. Please try again.');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _verifyOTP() async {
    final otp = _otp.text.trim();

    if (!RegExp(r'^\d{6}$').hasMatch(otp)) {
      _showError('Enter the valid 6-digit verification code.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _message = null;
    });

    try {
      final result = await ApiClient.instance.post(
        '/password/verify-otp',
        auth: false,
        body: {
          'email': _email.text.trim(),
          'otp': otp,
        },
      );

      if (!mounted) return;

      final data = result as Map;
      _resetToken = data['reset_token']?.toString();

      if (_resetToken == null || _resetToken!.isEmpty) {
        _showError('OTP verification failed. Please try again.');
        return;
      }

      setState(() {
        _step = 2;
        _message = 'Email verified successfully. Create your new password.';
      });
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError('Unable to verify OTP. Please try again.');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _resetPassword() async {
    final password = _password.text;
    final confirm = _confirmPassword.text;

    if (password.length < 8 ||
        !RegExp(r'[A-Z]').hasMatch(password) ||
        !RegExp(r'[a-z]').hasMatch(password) ||
        !RegExp(r'[0-9]').hasMatch(password) ||
        !RegExp(r'[^A-Za-z0-9]').hasMatch(password)) {
      _showError(
        'Password must contain at least 8 characters, '
        'uppercase, lowercase, number, and special character.',
      );
      return;
    }

    if (password != confirm) {
      _showError('Passwords do not match.');
      return;
    }

    if (_resetToken == null) {
      _showError('Please verify your OTP again.');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
      _message = null;
    });

    try {
      await ApiClient.instance.post(
        '/password/reset',
        auth: false,
        body: {
          'token': _resetToken,
          'password': password,
        },
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Password updated successfully!'),
          backgroundColor: primaryGreen,
        ),
      );

      Navigator.pop(context);
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError('Unable to update password. Please try again.');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Widget _messageWidget() {
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Text(
          _error!,
          style: const TextStyle(color: statusBad),
          textAlign: TextAlign.center,
        ),
      );
    }

    if (_message != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Text(
          _message!,
          style: const TextStyle(color: primaryGreen),
          textAlign: TextAlign.center,
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildButton(String label, VoidCallback action) {
    return ElevatedButton(
      onPressed: _loading ? null : action,
      child: _loading
          ? const SizedBox(
              height: 20,
              width: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Forgot Password'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (_step > 0) {
              setState(() {
                _step--;
                _error = null;
                _message = null;
              });
            } else {
              Navigator.pop(context);
            }
          },
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  Icons.lock_reset,
                  size: 60,
                  color: primaryGreen,
                ),
                const SizedBox(height: 20),

                Text(
                  _step == 0
                      ? 'Reset Your Password'
                      : _step == 1
                          ? 'Verify Your Email'
                          : 'Create New Password',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.bold,
                    color: primaryGreen,
                  ),
                ),

                const SizedBox(height: 12),

                Text(
                  _step == 0
                      ? 'Enter your registered email address to receive a verification code.'
                      : _step == 1
                          ? 'Enter the 6-digit OTP sent to ${_email.text.trim()}.'
                          : 'Create a strong new password for your account.',
                  textAlign: TextAlign.center,
                ),

                const SizedBox(height: 24),

                if (_step == 0) ...[
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email address',
                      prefixIcon: Icon(Icons.email_outlined),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _buildButton('Send OTP', _sendOTP),
                ],

                if (_step == 1) ...[
                  TextField(
                    controller: _otp,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(
                      labelText: '6-digit verification code',
                      prefixIcon: Icon(Icons.verified_user_outlined),
                      counterText: '',
                    ),
                  ),
                  const SizedBox(height: 20),
                  _buildButton('Verify OTP', _verifyOTP),
                  TextButton(
                    onPressed: _loading ? null : _sendOTP,
                    child: const Text('Resend OTP'),
                  ),
                ],

                if (_step == 2) ...[
                  TextField(
                    controller: _password,
                    obscureText: _obscurePassword,
                    decoration: InputDecoration(
                      labelText: 'New password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_off
                              : Icons.visibility,
                        ),
                        onPressed: () {
                          setState(() {
                            _obscurePassword = !_obscurePassword;
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _confirmPassword,
                    obscureText: _obscureConfirm,
                    decoration: InputDecoration(
                      labelText: 'Confirm new password',
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscureConfirm
                              ? Icons.visibility_off
                              : Icons.visibility,
                        ),
                        onPressed: () {
                          setState(() {
                            _obscureConfirm = !_obscureConfirm;
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  _buildButton('Reset Password', _resetPassword),
                ],

                _messageWidget(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
