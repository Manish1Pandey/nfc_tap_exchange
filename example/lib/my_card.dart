import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tap_exchange/tap_exchange.dart';

/// Loads and saves your own contact card on this phone.
abstract final class MyCard {
  static const _key = 'my_card';

  /// The card to start with, from `--dart-define-from-file=my_card.json`.
  static const _default = String.fromEnvironment('MY_CARD');
  static const _offeringKey = 'offering';

  /// Whether phones without the app may read the card.
  static Future<bool> offering() async =>
      await SharedPreferencesAsync().getBool(_offeringKey) ?? false;

  static Future<void> setOffering(bool on) =>
      SharedPreferencesAsync().setBool(_offeringKey, on);

  static Future<TapContact?> load() async {
    final text = await SharedPreferencesAsync().getString(_key);
    if (text == null && _default.isEmpty) return null;
    final map = jsonDecode(text ?? _default) as Map<String, dynamic>;
    return TapContact(
      name: map['name'] as String,
      phones: [if (map['phone'] case final String phone) phone],
      emails: [if (map['email'] case final String email) email],
      company: map['company'] as String?,
      website: map['website'] as String?,
    );
  }

  static Future<void> save(TapContact card) =>
      SharedPreferencesAsync().setString(
        _key,
        jsonEncode({
          'name': card.name,
          'phone': card.phones.firstOrNull,
          'email': card.emails.firstOrNull,
          'company': card.company,
          'website': card.website,
        }),
      );
}

/// Returns the edited card, or null if cancelled.
class EditCardPage extends StatefulWidget {
  const EditCardPage({super.key, this.card});
  final TapContact? card;

  @override
  State<EditCardPage> createState() => _EditCardPageState();
}

class _EditCardPageState extends State<EditCardPage> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.card?.name);
  late final _phone = TextEditingController(
    text: widget.card?.phones.firstOrNull,
  );
  late final _email = TextEditingController(
    text: widget.card?.emails.firstOrNull,
  );
  late final _company = TextEditingController(text: widget.card?.company);
  late final _website = TextEditingController(text: widget.card?.website);

  @override
  void dispose() {
    for (final field in [_name, _phone, _email, _company, _website]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    String? text(TextEditingController field) =>
        field.text.trim().isEmpty ? null : field.text.trim();
    final card = TapContact(
      name: _name.text.trim(),
      phones: [?text(_phone)],
      emails: [?text(_email)],
      company: text(_company),
      website: text(_website),
    );
    await MyCard.save(card);
    if (mounted) Navigator.pop(context, card);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My card')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Name'),
            textCapitalization: TextCapitalization.words,
            validator: (value) =>
                value!.trim().isEmpty ? 'Enter your name' : null,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _phone,
            decoration: const InputDecoration(labelText: 'Phone'),
            keyboardType: TextInputType.phone,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _email,
            decoration: const InputDecoration(labelText: 'Email'),
            keyboardType: TextInputType.emailAddress,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _company,
            decoration: const InputDecoration(labelText: 'Company'),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _website,
            decoration: const InputDecoration(labelText: 'Website'),
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 32),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    ),
  );
}
