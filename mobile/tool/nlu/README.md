# BizAble's form model

A small model of BizAble's own that reads what a shopkeeper says to the Sell screen and
the Assistant, and marks each word: the item, its quantity and unit, the rate (each) or
total, a discount in percent or rupees, cash, eSewa or on credit (उधारो), the customer's
name and mobile number, an item to take off, yes or no. It also says what a sentence is
for: sell, buy, expense, stock, question, money a customer paid back (collect), who owes
(owing), a reminder to pay (remind), an order to a dealer (order), or other.

It also reads the short answers a voice form gets when it asks one field at a time
(`lib/features/voice/voice_form.dart`): the sentence starts with the question that was
asked (`q_items`, `q_qty`, `q_rate`, `q_more`, `q_name`, `q_phone`, …), so "दुई" after
"How many?" is a quantity and "५५०" after "Price of one?" is a rate. About a fifth of the
sentences `generate.dart` makes are such answers, with the fillers speech to text writes
("हजुर", "um").

- **Runs on the phone, in plain Dart** (`lib/features/invoices/form_tagger.dart`): offline,
  nothing sent anywhere, no native library. About 1 MB (`assets/nlu/form_tagger.bin`).
- **Open and BizAble's own:** a standard bidirectional GRU tagger (about 1.1 million
  numbers), trained from scratch on sentences this folder makes. No outside model, weights
  or data went into it, so it is under the same licence as the rest of BizAble.
- **Reads the words as the app romanizes them** (`toRomanTranscript`): Nepali said in
  Devanagari, English, and romanized Nepali, mixed as people mix them.
- **The rules stay as the fallback** (`SaleFromSpeech.readByRules`): before the model has
  loaded, and when it finds nothing in a sentence.

## Retraining

```
dart run tool/nlu/generate.dart train.jsonl 110000 1
dart run tool/nlu/generate.dart dev.jsonl 6000 2
python tool/nlu/train.py train.jsonl dev.jsonl assets/nlu/form_tagger.bin
```

If the Dart VM crashes on a long run, make the set in pieces of 10,000 with different
seeds (`part11.jsonl 10000 11`, `part12.jsonl 10000 12`, …), run a piece again if it
crashes, then `cat part*.jsonl > train.jsonl` and copy one `.meta.json` to
`train.jsonl.meta.json`.

`generate.dart` writes the list of marks and purposes beside the sentences
(`train.jsonl.meta.json`), and `train.py` reads it from there, so a new mark or purpose is
added only in `form_tagger.dart` (`formTags`, `formIntents`). Sets made in several runs
can be joined with `cat` (keep one `.meta.json`).

`train.py` needs PyTorch and NumPy (the CPU build is enough; a few minutes). Then run
`flutter test`: the "BizAble’s own model" test checks it on real phrases, and
`test/field_answers_test.dart` on one-field answers.

To teach it something new (a way of saying a rate, a payment word, a product), add it to
`generate.dart` and retrain. The words are turned into features by `form_tagger.dart`
both when the sentences are made and on the phone, so the two can't drift apart.
