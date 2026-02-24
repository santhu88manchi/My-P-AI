import 'package:flutter/material.dart';

import '../profiles/profile_controller.dart';
import '../routes.dart';

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _nameController = TextEditingController();
  final _profileController = PaProfileController.instance;

  bool _ageVerified = false;

  @override
  void initState() {
    super.initState();
    _nameController.text = 'Adult User';
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _createProfile() {
    final created = _profileController.createProfile(
      displayName: _nameController.text,
      ageVerified: _ageVerified,
    );

    if (!created) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_profileController.statusMessage)),
      );
      return;
    }

    Navigator.of(context)
        .pushNamedAndRemoveUntil(PaRoutes.chat, (route) => false);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _profileController,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('PA Onboarding')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Create your profile',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Profile name',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            CheckboxListTile(
              value: _ageVerified,
              onChanged: (value) {
                setState(() {
                  _ageVerified = value ?? false;
                });
              },
              title: const Text('I confirm I am 18+'),
              subtitle: const Text('This app is for adults only.'),
            ),
            const SizedBox(height: 8),
            Text(
              'All engine and behavior settings are available in Settings after profile creation.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _createProfile,
              child: const Text('Create Profile'),
            ),
            const SizedBox(height: 12),
            Text(
              _profileController.statusMessage,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
