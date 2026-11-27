/// Recognises short spoken/typed answers to a yes/no question from the
/// assistant ("Is this correct?", "Cancel booking VL…?"), in Malayalam,
/// Manglish and English.
enum QuickReply { yes, no, other }

const _yes = {
  'yes', 'yeah', 'yep', 'ok', 'okay', 'confirm', 'sure', 'correct', 'haan', 'ha',
  'sheri', 'shari', 'seri', 'athe', 'ate', 'ശരി', 'അതെ', 'ഉറപ്പ്', 'ഓക്കെ',
};

const _no = {
  'no', 'nope', 'nah', 'dont', 'not', 'keep', 'nahi', 'venda', 'vendaa', 'alla',
  'വേണ്ട', 'വേണ്ടാ', 'അല്ല', 'ഇല്ല', 'റദ്ദാക്കേണ്ട',
};

/// Negative wins over positive, so "no, don't cancel, ok?" is a no.
QuickReply classifyQuickReply(String text) {
  final cleaned = text
      .toLowerCase()
      .replaceAll("'", '')
      .replaceAll('’', '')
      .replaceAll(RegExp(r'[.!?,।]'), ' ')
      .trim();
  if (cleaned.isEmpty) return QuickReply.other;
  final words = cleaned.split(RegExp(r'\s+')).toSet();
  // Only treat short utterances as quick answers; a full sentence goes to the
  // intent engine ("yes I need a tractor tomorrow" is a new request).
  if (words.length > 4) return QuickReply.other;
  if (words.any(_no.contains)) return QuickReply.no;
  if (words.any(_yes.contains)) return QuickReply.yes;
  return QuickReply.other;
}
