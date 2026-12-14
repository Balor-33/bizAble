import '../../app/format.dart';
import '../../domain/business_profile.dart';
import '../../domain/product.dart';

enum ContentType {
  caption('Social caption', 'caption'),
  description('Product description', 'description'),
  promo('Promo message', 'message');

  const ContentType(this.label, this.noun);

  final String label;
  final String noun;
}

enum ContentLanguage { english, nepali, both }

class GeneratedContent {
  const GeneratedContent(this.text, this.hashtags);

  final String text;
  final String hashtags;
}

/// Template-based stand-in for the backend's marketing endpoint
/// (POST /marketing/generate in BACKEND_API.md). Fills the business's own
/// details into ready-to-share text.
abstract final class CaptionGenerator {
  static GeneratedContent generate({
    required ContentType type,
    required ContentLanguage language,
    required Product product,
    required BusinessProfile business,
  }) {
    final city = business.location.split(',').first.trim();
    final price = Fmt.rs(product.price);
    final english = switch (type) {
      ContentType.caption =>
        'Carry a piece of Nepal wherever you go. Our handmade ${product.name} '
            'brings vibrant tradition to your everyday style — strong, useful, and '
            'made with care by local hands in $city. Now $price.',
      ContentType.description =>
        '${product.name} by ${business.name}. Handmade in $city from local '
            'materials, built to last and easy to use every day. Price: $price.',
      ContentType.promo =>
        'This week at ${business.name}: buy two ${product.name}s and save 10%. '
            'Visit us in $city or send a message to order. $price each.',
    };
    final nepali = switch (type) {
      ContentType.caption =>
        'जहाँ गए पनि नेपालको एउटा टुक्रा साथमा राख्नुहोस्। हाम्रो हातले बनाएको '
            '${product.name} ले तपाईंको दैनिक शैलीमा परम्पराको रंग थप्छ — $cityका '
            'स्थानीय हातले मायाले बनाइएको। मूल्य $price मात्र।',
      ContentType.description =>
        '${business.name} को ${product.name}। $cityमा स्थानीय सामग्रीबाट हातले '
            'बनाइएको, टिकाउ र दैनिक प्रयोगका लागि सजिलो। मूल्य: $price।',
      ContentType.promo =>
        'यो हप्ता ${business.name} मा: दुई वटा ${product.name} किन्नुहोस् र १०% बचत '
            'गर्नुहोस्। $cityमा आउनुहोस् वा अर्डरका लागि सन्देश पठाउनुहोस्।',
    };
    final text = switch (language) {
      ContentLanguage.english => english,
      ContentLanguage.nepali => nepali,
      ContentLanguage.both => '$english\n\n$nepali',
    };
    final tag = product.name.split(' ').first;
    return GeneratedContent(text, '#MadeInNepal #${tag}Craft #SupportLocal');
  }
}
