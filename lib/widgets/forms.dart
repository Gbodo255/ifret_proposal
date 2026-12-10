import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/tokens.dart';
import 'ui.dart';

class _PhoneFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = formatPhone(newValue.text);
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}

class IfTextField extends StatefulWidget {
  const IfTextField({
    super.key,
    this.label,
    this.hint,
    this.initialValue,
    this.placeholder,
    this.prefix,
    this.suffix,
    this.icon,
    this.keyboardType,
    this.inputFormatters,
    this.autofillHints,
    this.onChanged,
    this.minLines = 1,
    this.filled = false,
    this.error,
    this.controller,
    this.password = false,
  });

  /// Saisie masquée, avec un bouton pour l'afficher.
  final bool password;

  /// Message d'erreur affiché sous le champ, à la place de l'aide.
  final String? error;
  final TextEditingController? controller;

  final String? label;
  final String? hint;
  final String? initialValue;
  final String? placeholder;
  final String? prefix;
  final String? suffix;
  final IconData? icon;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final Iterable<String>? autofillHints;
  final ValueChanged<String>? onChanged;
  final int minLines;

  /// Zone de texte grise sans bordure (explication libre).
  final bool filled;

  @override
  State<IfTextField> createState() => _IfTextFieldState();
}

class _IfTextFieldState extends State<IfTextField> {
  final _focus = FocusNode();
  bool _hidden = true;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final multi = widget.minLines > 1;
    Widget affix(String text, {required bool end}) => Container(
          padding: end ? const EdgeInsets.only(left: 8) : const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            border: Border(left: end ? BorderSide(color: c.line) : BorderSide.none, right: end ? BorderSide.none : BorderSide(color: c.line)),
          ),
          child: Text(text, style: TextStyle(fontSize: 15, fontWeight: end ? FontWeight.w400 : FontWeight.w500, color: end ? c.muted : c.ink)),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (widget.label != null) Text(widget.label!, style: const TextStyle(fontWeight: FontWeight.w500)),
        GestureDetector(
          onTap: _focus.requestFocus,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: EdgeInsets.symmetric(horizontal: widget.filled ? 14 : 12, vertical: multi ? 12 : 0),
            decoration: BoxDecoration(
              color: widget.filled ? c.fill : c.surface,
              borderRadius: BorderRadius.circular(kRadius),
              border: widget.filled && !_focus.hasFocus ? null : Border.all(color: widget.error != null ? c.danger : (_focus.hasFocus ? c.ink : c.lineStrong), width: 1.5),
            ),
            child: Row(
              crossAxisAlignment: multi ? CrossAxisAlignment.start : CrossAxisAlignment.center,
              spacing: 8,
              children: [
                if (widget.icon != null) Icon(widget.icon, color: c.muted),
                if (widget.prefix != null) affix(widget.prefix!, end: false),
                Expanded(
                  child: TextFormField(
                    focusNode: _focus,
                    controller: widget.controller,
                    initialValue: widget.controller == null ? widget.initialValue : null,
                    keyboardType: widget.keyboardType,
                    inputFormatters: widget.inputFormatters,
                    autofillHints: widget.autofillHints,
                    obscureText: widget.password && _hidden,
                    enableSuggestions: !widget.password,
                    autocorrect: !widget.password,
                    onChanged: widget.onChanged,
                    minLines: widget.minLines,
                    maxLines: multi ? 6 : 1,
                    style: TextStyle(fontSize: widget.filled ? 14 : 15, height: 22 / 15, color: c.ink),
                    decoration: InputDecoration.collapsed(hintText: widget.placeholder, hintStyle: TextStyle(color: c.muted)),
                  ),
                ),
                if (widget.suffix != null) affix(widget.suffix!, end: true),
                if (widget.password)
                  IconButton(
                    tooltip: _hidden ? 'Afficher le mot de passe' : 'Masquer le mot de passe',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _hidden = !_hidden),
                    icon: Icon(_hidden ? LucideIcons.eye : LucideIcons.eyeOff, color: c.muted, size: 20),
                  ),
              ],
            ),
          ),
        ),
        if (widget.error != null)
          Semantics(liveRegion: true, child: Text(widget.error!, style: Ts.small.copyWith(fontWeight: FontWeight.w600, color: c.danger)))
        else if (widget.hint != null)
          Text(widget.hint!, style: Ts.small.copyWith(color: c.muted)),
      ],
    );
  }
}

class PhoneField extends StatelessWidget {
  const PhoneField({super.key, this.label = 'Numéro de téléphone', this.initialValue = '', this.hint, this.onChanged, this.error});
  final String? error;
  final String label;
  final String initialValue;
  final String? hint;

  /// Reçoit les chiffres seuls, sans espaces.
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => IfTextField(
        label: label,
        hint: hint,
        error: error,
        prefix: '+229',
        placeholder: '01 97 00 00 00',
        initialValue: formatPhone(initialValue),
        keyboardType: TextInputType.phone,
        autofillHints: const [AutofillHints.telephoneNumberNational],
        inputFormatters: [_PhoneFormatter()],
        onChanged: onChanged == null ? null : (v) => onChanged!(v.replaceAll(' ', '')),
      );
}

/// Code à cases. Un seul champ invisible reçoit la saisie : le clavier,
/// le collage et le remplissage automatique du SMS fonctionnent d'un bloc.
class OtpInput extends StatefulWidget {
  const OtpInput({super.key, this.length = 6, this.onChanged, required this.label, this.large = false, this.controller});
  final int length;
  final ValueChanged<String>? onChanged;
  final String label;

  /// Grandes cases grises du code de livraison.
  final bool large;

  /// Pour vider le champ depuis l'écran (code refusé).
  final TextEditingController? controller;

  @override
  State<OtpInput> createState() => _OtpInputState();
}

class _OtpInputState extends State<OtpInput> {
  late final _controller = widget.controller ?? TextEditingController();
  final _focus = FocusNode();

  void _refresh() => setState(() {});

  @override
  void initState() {
    super.initState();
    _focus.addListener(_refresh);
    _controller.addListener(_refresh);
  }

  @override
  void dispose() {
    _controller.removeListener(_refresh);
    if (widget.controller == null) _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final value = _controller.text;
    final large = widget.large;
    return Semantics(
      label: widget.label,
      child: Stack(
        alignment: large ? Alignment.center : Alignment.centerLeft,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: large ? Alignment.center : Alignment.centerLeft,
            child: Row(
              spacing: large ? 10 : 8,
              children: [
                for (var i = 0; i < widget.length; i++)
                  () {
                    final current = _focus.hasFocus && i == value.length;
                    return Container(
                      width: large ? 64 : 48,
                      height: large ? 76 : 56,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: large && !current ? c.fill : c.surface,
                        borderRadius: BorderRadius.circular(kRadius),
                        border: large && !current
                            ? null
                            : Border.all(color: current ? c.ink : c.lineStrong, width: 1.5),
                      ),
                      child: Text(i < value.length ? value[i] : '', style: Ts.num(large ? 32 : 26)),
                    );
                  }(),
              ],
            ),
          ),
          Positioned.fill(
            child: Opacity(
              opacity: 0,
              child: TextField(
                controller: _controller,
                focusNode: _focus,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(widget.length)],
                showCursor: false,
                enableInteractiveSelection: false,
                decoration: const InputDecoration(border: InputBorder.none),
                onChanged: widget.onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class IfCheckbox extends StatelessWidget {
  const IfCheckbox({super.key, required this.label, this.description, required this.value, required this.onChanged});
  final String label;
  final String? description;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Semantics(
      checked: value,
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(kRadius),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: value ? c.primary : c.surface,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: value ? c.onPrimary : c.lineStrong, width: 1.5),
                ),
                child: value ? Icon(LucideIcons.check, size: 16, color: c.onPrimary) : null,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(label, style: const TextStyle(fontSize: 15, height: 22 / 15)),
                    if (description != null) Text(description!, style: Ts.small.copyWith(color: c.muted)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Quantité entière : boutons − et +, et le chiffre se tape directement (ex. 100 colis).
/// Un champ vidé ou hors limites reprend la dernière valeur valable en quittant le champ.
class QuantityStepper extends StatefulWidget {
  const QuantityStepper({super.key, required this.label, required this.value, required this.onChanged, this.min = 1, this.max = 999, this.fieldKey});
  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  final int min;
  final int max;

  /// Clé du champ de saisie (tests).
  final Key? fieldKey;

  @override
  State<QuantityStepper> createState() => _QuantityStepperState();
}

class _QuantityStepperState extends State<QuantityStepper> {
  late final _text = TextEditingController(text: '${widget.value}');
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _show(widget.value);
    });
  }

  @override
  void didUpdateWidget(QuantityStepper old) {
    super.didUpdateWidget(old);
    // Valeur changée par les boutons ou ailleurs : le champ suit, sauf pendant la saisie du même nombre.
    if (int.tryParse(_text.text) != widget.value) _show(widget.value);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _show(int value) {
    final text = '$value';
    if (_text.text != text) _text.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  void _typed(String text) {
    final v = int.tryParse(text);
    if (v != null && v >= widget.min && v <= widget.max && v != widget.value) widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final value = widget.value;
    Widget button(IconData icon, String name, int next) {
      final enabled = next >= widget.min && next <= widget.max;
      return Box(
        width: 40,
        height: 40,
        radius: kRadius,
        color: c.surface,
        border: BorderSide(color: enabled ? c.lineStrong : c.line, width: 1.5),
        label: name,
        onTap: enabled
            ? () {
                _focus.unfocus();
                widget.onChanged(next);
              }
            : null,
        child: Icon(icon, color: enabled ? c.ink : c.muted.withValues(alpha: .5)),
      );
    }

    final typed = int.tryParse(_text.text);
    final outOfRange = _focus.hasFocus && (typed == null || typed < widget.min || typed > widget.max);
    return Row(
      spacing: 16,
      children: [
        Expanded(child: Text(widget.label, style: const TextStyle(fontWeight: FontWeight.w500))),
        Row(
          spacing: 8,
          children: [
            button(LucideIcons.minus, 'Diminuer', value - 1),
            Container(
              width: 72,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(kRadius),
                border: Border.all(color: outOfRange ? c.danger : c.lineStrong, width: 1.5),
              ),
              child: Semantics(
                label: widget.label,
                child: TextField(
                  key: widget.fieldKey,
                  controller: _text,
                  focusNode: _focus,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter('${widget.max}'.length)],
                  onChanged: (t) {
                    setState(() {});
                    _typed(t);
                  },
                  onTap: () => _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length),
                  style: Ts.h2.copyWith(color: c.ink),
                  decoration: InputDecoration.collapsed(hintText: '${widget.min}', hintStyle: Ts.h2.copyWith(color: c.lineStrong)),
                ),
              ),
            ),
            button(LucideIcons.plus, 'Augmenter', value + 1),
          ],
        ),
      ],
    );
  }
}


/// Choix de l'opérateur Mobile Money. [operators] : clés de [mobileMoney] proposées (toutes par défaut).
/// [phone] : numéro affiché sous chaque opérateur ; nul quand un champ du numéro suit.
class PaymentMethodPicker extends StatelessWidget {
  const PaymentMethodPicker({super.key, required this.value, required this.onChanged, this.phone, this.operators});
  final String value;
  final ValueChanged<String> onChanged;
  final String? phone;
  final List<String>? operators;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        const Padding(padding: EdgeInsets.only(bottom: 4), child: Text('Payer avec', style: TextStyle(fontWeight: FontWeight.w500))),
        for (final MapEntry(key: id, value: name) in mobileMoney.entries.where((e) => operators?.contains(e.key) ?? true))
          Box(
            radius: kRadius,
            color: value == id ? c.primarySoft : c.surface,
            border: BorderSide(color: value == id ? c.ink : c.lineStrong, width: 1.5),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            selected: value == id,
            onTap: () => onChanged(id),
            child: Row(
              spacing: 12,
              children: [
                // shortcut: initiale à la place du logo, à remplacer quand l'agrégateur de paiement fournit les logos officiels.
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: c.fillSoft, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.line)),
                  child: Text(name[0], style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: const TextStyle(fontSize: 15, height: 22 / 15, fontWeight: FontWeight.w500)),
                      if (phone != null) Text('+229 ${formatPhone(phone!)}', style: Ts.small.copyWith(color: c.muted)),
                    ],
                  ),
                ),
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: value == id ? c.primary : c.surface,
                    border: Border.all(color: value == id ? c.onPrimary : c.lineStrong, width: 1.5),
                  ),
                  child: value == id ? Container(width: 8, height: 8, decoration: BoxDecoration(color: c.onPrimary, shape: BoxShape.circle)) : null,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Qui paie : l'opérateur et le numéro à débiter, choisis avant chaque paiement.
class PayerController extends ChangeNotifier {
  /// [_operator] : clé de [mobileMoney] ; [_phone] : 10 chiffres.
  PayerController(this._operator, this._phone);

  /// Prérempli avec le compte Mobile Money par défaut ; son opérateur, s'il n'est plus accepté,
  /// cède la place au premier des [operators].
  factory PayerController.fromAccount(MoneyAccount account, List<String> operators) =>
      PayerController(operators.isEmpty || operators.contains(account.operator) ? account.operator : operators.first, account.phone);

  String _operator;
  String _phone;
  bool _tried = false;

  /// Clé de [mobileMoney] (mtn, moov, celtiis).
  String get operator => _operator;
  set operator(String value) {
    _operator = value;
    notifyListeners();
  }

  /// Chiffres seuls, 10 chiffres.
  String get phone => _phone;
  set phone(String value) {
    _phone = value;
    notifyListeners();
  }

  /// Erreur du numéro, montrée après un premier essai de paiement.
  String? get error => _tried ? phoneError(_phone) : null;

  /// Au moment de payer : vrai si le numéro est bon ; sinon l'erreur s'affiche.
  bool validate() {
    _tried = true;
    notifyListeners();
    return phoneError(_phone) == null;
  }
}

/// Formulaire du payeur : opérateur (seulement ceux qu'accepte le serveur) et numéro à débiter.
/// La demande de paiement arrive sur ce téléphone ; il peut différer du compte enregistré.
class PayerForm extends StatelessWidget {
  const PayerForm({super.key, required this.controller, required this.operators});
  final PayerController controller;

  /// Clés de [mobileMoney] proposées.
  final List<String> operators;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            PaymentMethodPicker(value: controller.operator, operators: operators, onChanged: (o) => controller.operator = o),
            PhoneField(
              label: 'Numéro à débiter',
              initialValue: controller.phone,
              hint: 'La demande de paiement arrivera sur ce numéro.',
              error: controller.error,
              onChanged: (v) => controller.phone = v,
            ),
          ],
        ),
      );
}

/// Note de 1 à 5 étoiles.
class RatingInput extends StatelessWidget {
  const RatingInput({super.key, required this.value, required this.onChanged, required this.label, this.size = 36});
  final int value;
  final ValueChanged<int> onChanged;
  final String label;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Semantics(
      label: label,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          for (var i = 1; i <= 5; i++)
            Semantics(
              label: '$i ${i > 1 ? 'étoiles' : 'étoile'}',
              button: true,
              selected: value == i,
              child: InkWell(
                onTap: () => onChanged(i),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  // Étoile pleine jaune cernée d'encre : le jaune seul ne contraste pas assez sur blanc.
                  child: Stack(
                    children: [
                      if (i <= value) Icon(Icons.star_rounded, size: size + 4, color: c.primary),
                      Icon(Icons.star_outline_rounded, size: size + 4, color: i <= value ? c.ink : c.lineStrong),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class ChatInput extends StatefulWidget {
  const ChatInput({super.key, required this.onSend, this.onAttach});
  final ValueChanged<String> onSend;
  final VoidCallback? onAttach;

  @override
  State<ChatInput> createState() => _ChatInputState();
}

class _ChatInputState extends State<ChatInput> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    widget.onSend(text);
    setState(_controller.clear);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final empty = _controller.text.trim().isEmpty;
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(kRadius), borderSide: BorderSide(color: c.lineStrong, width: 1.5));
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.line))),
      child: Row(
        spacing: 4,
        children: [
          if (widget.onAttach != null) IconBtn(LucideIcons.camera, label: 'Joindre une photo', tone: IbTone.ghost, size: 44, onTap: widget.onAttach),
          Expanded(
            child: SizedBox(
              height: 44,
              child: TextField(
                controller: _controller,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _send(),
                textInputAction: TextInputAction.send,
                style: TextStyle(fontSize: 15, color: c.ink),
                decoration: InputDecoration(
                  hintText: 'Écrire un message',
                  hintStyle: TextStyle(color: c.muted),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  enabledBorder: border,
                  focusedBorder: border.copyWith(borderSide: BorderSide(color: c.ink, width: 1.5)),
                ),
              ),
            ),
          ),
          Box(
            width: 44,
            height: 44,
            radius: kRadius,
            color: empty ? c.fillSoft : c.primary,
            label: 'Envoyer',
            onTap: empty ? null : _send,
            child: Icon(LucideIcons.send, color: empty ? c.muted : c.onPrimary),
          ),
        ],
      ),
    );
  }
}

// ───────────── Vérification des champs ─────────────

String? requiredError(String value, String message) => value.trim().isEmpty ? message : null;

/// Un numéro béninois compte 10 chiffres et commence par 01.
String? phoneError(String digits) {
  if (digits.isEmpty) return 'Indique un numéro de téléphone.';
  if (digits.length != 10) return 'Le numéro doit compter 10 chiffres.';
  if (!digits.startsWith('01')) return 'Un numéro béninois commence par 01.';
  return null;
}

/// Règle du serveur : 8 caractères au moins.
String? passwordError(String value) {
  if (value.isEmpty) return 'Choisis un mot de passe.';
  if (value.length < 8) return 'Le mot de passe doit compter au moins 8 caractères.';
  if (value.length > 128) return 'Le mot de passe est trop long.';
  return null;
}

/// L'e-mail est facultatif : seule une adresse mal formée est signalée.
String? emailError(String value) {
  final v = value.trim();
  if (v.isEmpty || RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v)) return null;
  return 'Cette adresse e-mail n’est pas valide.';
}
