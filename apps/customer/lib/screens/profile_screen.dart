import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:design_system/design_system.dart';
import 'package:localization/localization.dart';
import '../state/app_state.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late TextEditingController _nameController;
  late TextEditingController _emailController;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _emailController = TextEditingController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = AppStateProvider.of(context);
      setState(() {
        _nameController.text = state.currentUser?.name ?? '';
        _emailController.text = state.currentUser?.email ?? '';
      });
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    final loc = GBLocalizations.of(context);
    final isHi = loc.isHindi;

    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 85,
      );

      if (picked != null) {
        setState(() => _isSaving = true);
        final bytes = await picked.readAsBytes();
        final base64Str = base64Encode(bytes);
        final mime = picked.name.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
        final dataUri = 'data:$mime;base64,$base64Str';

        final state = AppStateProvider.of(context);
        final ok = await state.uploadAvatar(dataUri);
        setState(() => _isSaving = false);

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                ok
                    ? (isHi ? 'प्रोफ़ाइल फ़ोटो सफलतापूर्वक अपडेट हो गई!' : 'Profile photo updated successfully!')
                    : (isHi ? 'फ़ोटो अपलोड विफल रहा' : 'Failed to update photo'),
              ),
              backgroundColor: ok ? GBColors.success : GBColors.error,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(loc.isHindi ? 'फोटो चुनने में समस्या हुई। कृपया पुनः प्रयास करें।' : 'Could not select photo. Please try again.'),
            backgroundColor: GBColors.error,
          ),
        );
      }
    }
  }

  Future<void> _handleSave() async {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final emailTrimmed = _emailController.text.trim();
    if (emailTrimmed.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(emailTrimmed)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(loc.isHindi ? 'कृपया मान्य ईमेल पता दर्ज करें।' : 'Please enter a valid email address.'),
          backgroundColor: GBColors.warning,
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    final success = await state.updateProfile(
      name: _nameController.text.trim(),
      email: emailTrimmed,
    );
    setState(() => _isSaving = false);

    if (mounted) {
      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(loc.tr('profile_updated'))),
        );
        Navigator.of(context).pop();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(loc.tr('network_error')), backgroundColor: GBColors.error),
        );
      }
    }
  }

  ImageProvider? _getAvatarImage(String? avatarUrl) {
    if (avatarUrl == null || avatarUrl.isEmpty) return null;
    if (avatarUrl.startsWith('data:image')) {
      try {
        final commaIdx = avatarUrl.indexOf(',');
        if (commaIdx != -1) {
          final base64Data = avatarUrl.substring(commaIdx + 1);
          return MemoryImage(base64Decode(base64Data));
        }
      } catch (_) {}
    } else if (avatarUrl.startsWith('http')) {
      return NetworkImage(avatarUrl);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateProvider.of(context);
    final loc = GBLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final user = state.currentUser;
    final phone = user?.phone ?? '';
    final avatarImg = _getAvatarImage(user?.avatarUrl);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: loc.isHindi ? 'पीछे जाएं' : 'Back',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(loc.tr('profile_title'), style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          children: [
            Center(
              child: Stack(
                children: [
                  GestureDetector(
                    onTap: _pickAvatar,
                    child: Container(
                      width: 96,
                      height: 96,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: GBColors.primary.withAlpha(25),
                        border: Border.all(color: GBColors.primary, width: 2.5),
                        image: avatarImg != null
                            ? DecorationImage(image: avatarImg, fit: BoxFit.cover)
                            : null,
                      ),
                      child: avatarImg == null
                          ? Center(
                              child: Text(
                                _nameController.text.isNotEmpty
                                    ? _nameController.text[0].toUpperCase()
                                    : (phone.isNotEmpty ? phone.substring(phone.length - 2) : 'GB'),
                                style: const TextStyle(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w900,
                                  color: GBColors.primary,
                                ),
                              ),
                            )
                          : null,
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: GestureDetector(
                      onTap: _pickAvatar,
                      child: Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: GBColors.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
                        ),
                        child: const Icon(Icons.camera_alt, size: 16, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Username
            Text(
              loc.isHindi ? 'यूज़रनेम' : 'Username',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              key: const Key('field_profile_username'),
              controller: _nameController,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.person_outline),
                hintText: loc.isHindi ? 'उदा. अनीता देवी' : 'e.g. Anita Devi',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
            ),
            const SizedBox(height: 18),

            // Email Address
            Text(
              loc.isHindi ? 'ईमेल पता' : 'Email Address',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
              ),
            ),
            const SizedBox(height: 6),
            TextField(
              key: const Key('field_profile_email'),
              controller: _emailController,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.email_outlined),
                hintText: 'user@example.com',
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
            ),
            const SizedBox(height: 28),

            if (phone.isNotEmpty) ...[
              Text(
                loc.isHindi ? 'पंजीकृत मोबाइल नंबर' : 'Registered Mobile Number',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark ? GBColors.textMutedDark : GBColors.textMutedLight,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: isDark ? GBColors.borderDark : Colors.grey.shade300),
                ),
                child: Text(
                  '+91 $phone',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 20),
            ],

            // Save Changes Button
            GBPrimaryButton(
              label: loc.tr('save_changes'),
              isLoading: _isSaving,
              onPressed: _handleSave,
            ),
          ],
        ),
      ),
    );
  }
}
