import 'package:flutter/material.dart';

import '../profiles/profile_controller.dart';
import '../profiles/profile_settings.dart';
import '../routes.dart';

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _nameController = TextEditingController();
  final _instructionsController = TextEditingController();
  final _profileController = PaProfileController.instance;

  bool _ageVerified = false;
  bool _adultModeEnabled = true;
  bool _learningEnabled = true;
  int _wakewordMode = PaWakewordMode.background;

  @override
  void initState() {
    super.initState();
    _nameController.text = 'Adult User';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _instructionsController.dispose();
    super.dispose();
  }

  void _createProfile() {
    final created = _profileController.createProfile(
      displayName: _nameController.text,
      ageVerified: _ageVerified,
      adultModeEnabled: _adultModeEnabled,
      learningEnabled: _learningEnabled,
      wakewordMode: _wakewordMode,
      customSystemInstructions: _instructionsController.text,
    );

    if (!created) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_profileController.statusMessage)),
      );
      return;
    }

    Navigator.of(context).pushNamedAndRemoveUntil(PaRoutes.chat, (route) => false);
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
              'Create your adult profile',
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
            DropdownButtonFormField<int>(
              value: _wakewordMode,
              items: PaWakewordMode.all
                  .map(
                    (mode) => DropdownMenuItem<int>(
                      value: mode,
                      child: Text(PaWakewordMode.label(mode)),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (value) {
                if (value == null) {
                  return;
                }
                setState(() {
                  _wakewordMode = value;
                });
              },
              decoration: const InputDecoration(
                labelText: 'Wake word mode',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              value: _adultModeEnabled,
              onChanged: (value) {
                setState(() {
                  _adultModeEnabled = value;
                });
              },
              title: const Text('Adult mode'),
              subtitle: const Text('Allow consensual 18+ explicit content.'),
            ),
            SwitchListTile(
              value: _learningEnabled,
              onChanged: (value) {
                setState(() {
                  _learningEnabled = value;
                });
              },
              title: const Text('Learning enabled'),
              subtitle: const Text(
                'Learn from experience and conversation by default.',
              ),
            ),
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
            TextField(
              controller: _instructionsController,
              minLines: 3,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'Custom system instructions (optional)',
                hintText: 'Example: Always be concise and playful.',
                border: OutlineInputBorder(),
              ),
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
