import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'account_api.dart';

/// 이용약관 · 개인정보처리방침. 서버의 글(server/legal/*.txt)이 본이고, 인터넷이 없으면 앱에 든 같은 글을 보여 준다.
enum LegalDoc {
  terms('이용약관'),
  privacy('개인정보처리방침');

  const LegalDoc(this.label);
  final String label;
}

/// 가입할 때 동의하는 글의 판. 글의 뜻이 바뀌면 올린다 — 서버가 학생마다 어느 판에 동의했는지 적어 둔다.
const int kLegalVersion = 1;

class LegalText {
  const LegalText(this.title, this.body);
  final String title, body;

  /// 앱에 든 글. 운영자 이름과 연락처는 공개 저장소에 적지 않으므로 여기서는 일반적인 말로 채운다.
  static Future<LegalText> bundled(LegalDoc doc, String server, [AssetBundle? bundle]) async {
    final raw = (await (bundle ?? rootBundle).loadString('assets/legal/${doc.name}.txt'))
        .replaceAll('\r\n', '\n')
        .replaceAll('{{운영자}}', '솔빗 운영팀')
        .replaceAll('{{책임자}}', '솔빗 운영팀')
        .replaceAll('{{연락처}}', '앱의 설정에서 버그·불편 신고')
        .replaceAll('{{주소}}', server.trim().replaceAll(RegExp(r'/+$'), ''))
        .trim();
    final cut = raw.indexOf('\n');
    return LegalText(raw.substring(0, cut), raw.substring(cut + 1).trim());
  }

  static Future<LegalText> load(LegalDoc doc, String server) async {
    try {
      final (title, body) = await AccountApi(server).legal(doc.name);
      if (title.isNotEmpty && body.isNotEmpty) return LegalText(title, body);
    } on ApiError catch (_) {}
    return bundled(doc, server);
  }
}
