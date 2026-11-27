/// Recognises short spoken/typed answers to a yes/no question from the
/// assistant ("Is this correct?", "Cancel booking VL…?"), in Malayalam,
/// Manglish and English.
enum QuickReply { yes, no, other }

const _yes = {
  'yes', 'yeah', 'yea', 'ya', 'yah', 'yup', 'yep', 'ok', 'okay', 'okey', 'k', 'confirm',
  'confirmed', 'sure', 'correct', 'right', 'fine', 'good', 'great', 'perfect', 'alright',
  'done', 'proceed', 'haan', 'ha', 'sheri', 'shari', 'seri', 'sari', 'athe', 'ate',
  'mathi', 'madhi', 'aayikotte', 'ayikotte', 'cheyyu', 'cheyyoo',
  'ശരി', 'ശെരി', 'അതെ', 'ഉറപ്പ്', 'ഓക്കെ', 'ഓകെ', 'മതി', 'ആയിക്കോട്ടെ', 'ചെയ്യൂ', 'ചെയ്തോളൂ',
};

/// Phrases that mean "go ahead" even without a yes-word.
const _yesPhrases = [
  'book it', 'book that', 'book this', 'go ahead', 'do it', 'that works', 'sounds good',
  'ബുക്ക് ചെയ്യ', 'book cheyy',
];

/// Words that carry booking details: a sentence with these is a (changed)
/// request, not a bare "yes".
const _details = {
  'tractor', 'tiller', 'harvester', 'pump', 'sprayer', 'today', 'tomorrow', 'morning',
  'afternoon', 'evening', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday',
  'saturday', 'sunday', 'acre', 'acres', 'cent', 'cents', 'need', 'want',
  'നാളെ', 'ഇന്ന്', 'രാവിലെ', 'ഉച്ച', 'വൈകുന്നേരം', 'ട്രാക്ടർ', 'ടില്ലർ', 'ഹാർവെസ്റ്റർ',
  'പമ്പ്', 'സ്പ്രേയർ', 'ഏക്കർ', 'സെന്റ്', 'വേണം',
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
  // Only short answers without booking details are quick answers; "yes I
  // need a tractor tomorrow" is a new request for the intent engine.
  if (words.length > 8 || words.any(_details.contains)) return QuickReply.other;
  if (words.any(_no.contains)) return QuickReply.no;
  if (words.any(_yes.contains) || _yesPhrases.any(cleaned.contains)) return QuickReply.yes;
  return QuickReply.other;
}
