import 'package:flutter/material.dart';

import '../core/api_client.dart';
import '../core/session.dart';
import '../models/models.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.onLogout,
    required this.isActive,
  });

  final VoidCallback onLogout;
  final bool isActive;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.isActive) _loadProfile();
  }

  @override
  void didUpdateWidget(covariant ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) _loadProfile();
  }

  Future<void> _loadProfile() async {
    try {
      final result = await ApiClient.instance.get('/me/profile');
      await Session.instance.updateUser(
        User.fromJson(Map<String, dynamic>.from(result as Map)),
      );
      if (mounted) setState(() => _error = null);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to refresh profile details.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editProfile(User user) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _EditProfileDialog(initialName: user.fullName),
    );
    if (name == null || !mounted) return;

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ApiClient.instance.patch(
        '/me/profile',
        body: {'full_name': name},
      );
      await Session.instance.updateUser(
        User.fromJson(Map<String, dynamic>.from(result as Map)),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Profile updated.')),
        );
      }
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to update your profile.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text('Are you sure you want to log out of CropWise?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) widget.onLogout();
  }

  String _memberSince(DateTime value) {
    final date = value.toLocal();
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    return '${months[date.month - 1]} ${date.day}, ${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Profile'),
        backgroundColor: const Color(0xFF124B30),
        foregroundColor: Colors.white,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset('assets/images/dashboard_field.png', fit: BoxFit.cover),
          const ColoredBox(color: Color(0x400B2B18)),
          SafeArea(
            top: false,
            child: ListenableBuilder(
              listenable: Session.instance,
              builder: (context, _) {
                final user = Session.instance.user;
                if (user == null) {
                  return const Center(
                    child: Text('Profile information is unavailable.'),
                  );
                }
                return LayoutBuilder(
                  builder: (context, constraints) => Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(20, 22, 20, 28),
                        children: [
                          const Center(
                            child: CircleAvatar(
                              radius: 48,
                              backgroundColor: Color(0xFFE4F2E5),
                              child: Icon(Icons.person_rounded, size: 58, color: Color(0xFF247447)),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            user.fullName,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800, color: Color(0xFF10472E)),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '@${user.username}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 16, color: Color(0xFF466B55)),
                          ),
                          const SizedBox(height: 20),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                            decoration: BoxDecoration(
                              color: const Color(0xE3E7F5E4),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Row(
                              children: [
                                Icon(Icons.spa_rounded, size: 34, color: Color(0xFF328444)),
                                SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    'Smart Farming. Brighter Harvest.',
                                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Color(0xFF246B39)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 18),
                          Card(
                            color: Colors.white.withValues(alpha: 0.96),
                            child: Padding(
                              padding: const EdgeInsets.all(18),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Row(
                                    children: [
                                      Icon(Icons.account_circle_rounded, color: Color(0xFF247447), size: 27),
                                      SizedBox(width: 10),
                                      Text('Account Information', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF164A30))),
                                    ],
                                  ),
                                  const Divider(height: 24),
                                  if (user.email?.isNotEmpty == true)
                                    _infoRow(Icons.email_outlined, 'Email address', user.email!),
                                  _infoRow(Icons.alternate_email_rounded, 'Username', user.username),
                                  if (user.createdAt != null)
                                    _infoRow(Icons.calendar_month_outlined, 'Member since', _memberSince(user.createdAt!)),
                                  if (user.email?.isNotEmpty != true && user.createdAt == null)
                                    _infoRow(Icons.info_outline, 'Account', 'Profile details are limited.'),
                                ],
                              ),
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 10),
                            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF9F2525))),
                          ],
                          if (_loading) ...[
                            const SizedBox(height: 10),
                            const Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                          ],
                          const SizedBox(height: 16),
                          SizedBox(
                            height: 54,
                            child: FilledButton.icon(
                              onPressed: _loading ? null : () => _editProfile(user),
                              icon: const Icon(Icons.edit_rounded),
                              label: const Text('Edit Profile'),
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFFDDF3D5),
                                foregroundColor: const Color(0xFF176032),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
  height: 54,
  child: FilledButton.icon(
    onPressed: _confirmLogout,
    icon: const Icon(Icons.logout_rounded, color: Colors.white),
    label: const Text(
      'Log out',
      style: TextStyle(
        color: Colors.white,
        fontSize: 16,
        fontWeight: FontWeight.w800,
      ),
    ),
    style: FilledButton.styleFrom(
      backgroundColor: const Color(0xFFB4232D),
      foregroundColor: Colors.white,
      elevation: 2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
    ),
  ),
),
                          const SizedBox(height: 16),
                          const Text('CropWise', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF315B40), fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  
  Widget _infoRow(IconData icon, String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 22, color: const Color(0xFF176B3A)),
            const SizedBox(width: 12),
            SizedBox(
              width: 112,
              child: Text(
                label,
                style: const TextStyle(
                  color: Color(0xFF425348),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                  color: Color(0xFF172D20),
                ),
              ),
            ),
          ],
        ),
      );
}

class _EditProfileDialog extends StatefulWidget {
  const _EditProfileDialog({required this.initialName});

  final String initialName;

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.initialName);

  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Edit Profile'),
        content: Form(
          key: _formKey,
          child: TextFormField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            maxLength: 150,
            decoration: const InputDecoration(labelText: 'Full name'),
            validator: (value) {
              final name = value?.trim() ?? '';
              if (name.length < 2) return 'Enter your full name.';
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (_formKey.currentState?.validate() == true) {
                Navigator.pop(context, _name.text.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      );
}


  