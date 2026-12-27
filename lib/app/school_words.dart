// 만들어진 파일입니다. 고치지 말고 TSV 를 고쳐 tools/make_school_words.py 를 다시 돌리세요.
import 'home_line.dart' show SchoolWord;

/// 학교 → 홈에 돌아가며 보일 구호·교훈. 확인된 것만, 원문 그대로. 순서와 규칙은 lib/app/home_line.dart.
const kSchoolWords = <String, List<SchoolWord>>{
  '한양대': [
    // 공식. https://www.hanyang.ac.kr/web/www/ethics-charter
    SchoolWord('사랑의 실천'),
    // 글. https://hyu.wiki/%EC%8A%AC%EB%A1%9C%EA%B1%B4
    SchoolWord('The Engine of Korea'),
    // 공식. http://www.newshyu.com/news/articleView.html?idxno=1020581
    SchoolWord('애국한양'),
    // 공식. https://allsnsrank.com/youtube/video/ATaMAJqQ7wc
    SchoolWord('애국한양 선봉공대', from: '공과대학'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EA%B3%B5%EA%B3%BC%EB%8C%80%ED%95%99
    SchoolWord('애국한양 선봉공대 주체응화', from: '화학공학과·생명공학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('주체응화', from: '유기나노공학과'),
    // 공식. https://www.youtube.com/channel/UC-1Npb3ER2bBFAltI0QQuRQ
    SchoolWord('애국한양 선봉공대 최강기계', from: '기계공학부'),
    // 공식. https://orbi.kr/00060853415
    SchoolWord('애국한양 선봉공대 혁신전자', from: '융합전자공학부'),
    // 공식. https://orbi.kr/00042121869
    SchoolWord('애국한양 선봉공대 창조컴소', from: '컴퓨터소프트웨어학부'),
    // 공식. https://orbi.kr/00067102818
    SchoolWord('애국한양 선봉공대 선진정보', from: '정보시스템학과'),
    // 공식. https://blog.naver.com/hyu_datascience
    SchoolWord('애국한양 선봉공대 미래데사', from: '데이터사이언스학부'),
    // 공식. https://orbi.kr/00026209826
    SchoolWord('애국한양 선봉공대 열혈에너지', from: '에너지공학과'),
    // 공식. https://orbi.kr/00042264311
    SchoolWord('애국한양 선봉공대 비상시스템', from: '산업공학과·원자력공학과·자원환경공학과'),
    // 공식. https://orbi.kr/00021326048
    SchoolWord('애국한양 선봉공대 폭주자동차', from: '미래자동차공학과'),
    // 공식. https://orbi.kr/00034245297
    SchoolWord('애국한양 선봉공대 열정전생', from: '전기·생체공학부'),
    // 글. https://m.cafe.daum.net/hayangsindojae/1T5?boardType=
    SchoolWord('애국한양 선봉공대 한빛신소재', from: '신소재공학부'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EA%B3%B5%EA%B3%BC%EB%8C%80%ED%95%99
    SchoolWord('낭만반도체', from: '반도체공학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('통일건축', from: '건축학부·건축공학부'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EA%B3%B5%EA%B3%BC%EB%8C%80%ED%95%99
    SchoolWord('민족건설', from: '건설환경공학과'),
    // 공식. https://orbi.kr/00015522725
    SchoolWord('애국한양 단결의대', from: '의과대학'),
    // 글. https://orbi.kr/0003420686
    SchoolWord('애국한양 청년인문', from: '인문과학대학'),
    // 글. https://gall.dcinside.com/board/view/?id=4year_university&no=4394143
    SchoolWord('애국한양 청년인문 창조영문', from: '영어영문학과'),
    // 글. https://orbi.kr/0003480711
    SchoolWord('애국한양 청년인문 건설사학', from: '사학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('실천국문', from: '국어국문학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('자주중문', from: '중어중문학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('단결독문', from: '독어독문학과'),
    // 공식. https://orbi.kr/0007525858
    SchoolWord('진군사회대', from: '사회과학대학'),
    // 글. https://blog.naver.com/tweb1981/224247120873
    SchoolWord('애국한양 진군사회 통일관광', from: '관광학부'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('혁신자연', from: '자연과학대학'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('함께수학', from: '수학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('구심물리', from: '물리학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('도전화학', from: '화학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('질주생명', from: '생명과학과'),
    // 공식. https://orbi.kr/00077437949
    SchoolWord('애국한양 공명정대', from: '정책과학대학'),
    // 공식. https://orbi.kr/00077437949
    SchoolWord('애국한양 공명정대 진리정책', from: '정책학과'),
    // 공식. https://orbi.kr/00020106351
    SchoolWord('애국한양 전진경금', from: '경제금융대학'),
    // 공식. https://orbi.kr/00076615845
    SchoolWord('애국한양 민주경영', from: '경영대학'),
    // 공식. https://orbi.kr/00034380328
    SchoolWord('애국한양 실천사범', from: '사범대학'),
    // 공식. https://orbi.kr/00034380328
    SchoolWord('애국한양 실천사범 비상수교', from: '수학교육과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('민주교육', from: '교육학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('혁신교공', from: '교육공학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('민족국교', from: '국어교육과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('주체영교', from: '영어교육과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('창조응미', from: '응용미술교육과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4
    SchoolWord('창조미교', from: '응용미술교육과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%83%9D%ED%99%9C%EA%B3%BC%ED%95%99%EB%8C%80%ED%95%99
    SchoolWord('주체생활', from: '생활과학대학'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%83%9D%ED%99%9C%EA%B3%BC%ED%95%99%EB%8C%80%ED%95%99
    SchoolWord('명품의류', from: '의류학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%83%9D%ED%99%9C%EA%B3%BC%ED%95%99%EB%8C%80%ED%95%99
    SchoolWord('영양만점 식품영양', from: '식품영양학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('우주최강 실세실디', from: '실내건축디자인학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%9D%8C%EC%95%85%EB%8C%80%ED%95%99
    SchoolWord('민족음대', from: '음악대학'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%9D%8C%EC%95%85%EB%8C%80%ED%95%99
    SchoolWord('낭만작곡', from: '작곡과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%9D%8C%EC%95%85%EB%8C%80%ED%95%99
    SchoolWord('자주국악', from: '국악과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('불꽃예체', from: '예술·체육대학'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('막강체대', from: '체육학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('승리연영', from: '연극영화학과'),
    // 글. https://namu.wiki/w/%ED%95%9C%EC%96%91%EB%8C%80%ED%95%99%EA%B5%90/%EC%84%9C%EC%9A%B8%EC%BA%A0%ED%8D%BC%EC%8A%A4?uuid=4fc8302e-cbff-4cdc-898d-d40dd0a28e04
    SchoolWord('자유국제', from: '국제학부'),
  ],
  '서울대': [
    // 공식. https://identity.snu.ac.kr/ui/1
    SchoolWord('VERITAS LUX MEA (진리는 나의 빛)'),
    // 공식. https://inews.ewha.ac.kr/news/articleView.html?idxno=12850
    SchoolWord('자주관악'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80
    SchoolWord('화합하는 지성', from: '자유전공학부'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80
    SchoolWord('당신의 가능성에 불빛을', from: '자유전공학부'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%9D%B8%EB%AC%B8%EB%8C%80%ED%95%99
    SchoolWord('너와 나 우리, 심장반', from: '중어중문학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%9D%B8%EB%AC%B8%EB%8C%80%ED%95%99
    SchoolWord('살아있다면? 움직이겠니!', from: '영어영문학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%9D%B8%EB%AC%B8%EB%8C%80%ED%95%99
    SchoolWord('너와 나의 어울림', from: '서어서문학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%9D%B8%EB%AC%B8%EB%8C%80%ED%95%99
    SchoolWord('역사를 바꾸는 동력, 역동반', from: '서양사학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%9D%B8%EB%AC%B8%EB%8C%80%ED%95%99
    SchoolWord('思考뭉치반 Trouble Maker', from: '철학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%9D%B8%EB%AC%B8%EB%8C%80%ED%95%99
    SchoolWord('함께 만들어가는 변화의 울림, 공명반', from: '고고미술사학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%ED%9A%8C%EA%B3%BC%ED%95%99%EB%8C%80%ED%95%99
    SchoolWord('흔들림 없는 시대의 길잡이', from: '정치외교학부'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%ED%9A%8C%EA%B3%BC%ED%95%99%EB%8C%80%ED%95%99
    SchoolWord('사랑과 꿈이 넘치는', from: '경제학부'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%ED%9A%8C%EA%B3%BC%ED%95%99%EB%8C%80%ED%95%99
    SchoolWord('하나의 소리를 향한 다양성의 고민', from: '인류학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%ED%9A%8C%EA%B3%BC%ED%95%99%EB%8C%80%ED%95%99
    SchoolWord('잠재된 무한의 가능성을 여는 우리', from: '심리학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%ED%9A%8C%EA%B3%BC%ED%95%99%EB%8C%80%ED%95%99
    SchoolWord('시대와 공명하는 사람의 소리', from: '언론정보학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EA%B3%B5%EA%B3%BC%EB%8C%80%ED%95%99
    SchoolWord('불패(不敗)산공, 가족같은 산공', from: '산업공학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EA%B3%B5%EA%B3%BC%EB%8C%80%ED%95%99
    SchoolWord('이 시대 최후의 승자는 오직 재료공학뿐!', from: '재료공학부'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EA%B3%B5%EA%B3%BC%EB%8C%80%ED%95%99
    SchoolWord('대양을 뒤덮는 지성의 물결', from: '조선해양공학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EA%B3%B5%EA%B3%BC%EB%8C%80%ED%95%99
    SchoolWord('에너지 자원의 Pioneer ! 서울 공대 ERE 학우들 그대가 자랑스럽습니다', from: '에너지자원공학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%EB%B2%94%EB%8C%80%ED%95%99
    SchoolWord('미래를 밝히는 교육, 이제 시작!', from: '교육학과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%EB%B2%94%EB%8C%80%ED%95%99
    SchoolWord('전진하는 자의 벗', from: '국어교육과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%EB%B2%94%EB%8C%80%ED%95%99
    SchoolWord('참교육의 진리집합', from: '수학교육과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%EB%B2%94%EB%8C%80%ED%95%99
    SchoolWord('참교육의 만유인력', from: '물리교육과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%EB%B2%94%EB%8C%80%ED%95%99
    SchoolWord('나눔과 화합의 동적 평형', from: '화학교육과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%EB%B2%94%EB%8C%80%ED%95%99
    SchoolWord('생동하는 청년의 심장', from: '생물교육과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%EB%B2%94%EB%8C%80%ED%95%99
    SchoolWord('참교육의 활화산', from: '지구과학교육과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%EB%B2%94%EB%8C%80%ED%95%99
    SchoolWord('참교육의 CBD', from: '지리교육과'),
    // 글. https://namu.wiki/w/%EC%84%9C%EC%9A%B8%EB%8C%80%ED%95%99%EA%B5%90/%ED%95%99%EB%B6%80/%EC%82%AC%EB%B2%94%EB%8C%80%ED%95%99
    SchoolWord('POWER OF SNU 체육교육과', from: '체육교육과'),
  ],
  '연세대': [
    // 공식. https://yonsei.ac.kr/bbs/wj/161/773983/artclView.do
    SchoolWord('진리가 너희를 자유케 하리라'),
    // 글. https://orbi.kr/00070041434
    SchoolWord('통일연세'),
    // 글. https://namu.wiki/w/연세대학교/학부/공과대학
    SchoolWord('전진공대', from: '공과대학'),
    // 글. https://namu.wiki/w/연세대학교/FM
    SchoolWord('진군 이과대', from: '이과대학'),
    // 글. https://namu.wiki/w/연세대학교/FM
    SchoolWord('열혈 생명', from: '생명시스템대학'),
    // 공식. http://www.kunews.ac.kr/news/articleView.html?idxno=6688
    SchoolWord('청년 사림', from: '사회과학대학'),
    // 글. https://namu.wiki/w/연세대학교/학부/공과대학
    SchoolWord('막강공학 1반', from: '신소재공학과'),
    // 글. https://namu.wiki/w/연세대학교/학부/공과대학
    SchoolWord('불꽃 화공', from: '화공생명공학부'),
    // 글. https://namu.wiki/w/연세대학교/학부/공과대학
    SchoolWord('그 중에서 제일 잘 나가는 기계전사', from: '기계공학부'),
    // 글. https://namu.wiki/w/연세대학교/학부/공과대학
    SchoolWord('그 중에서 제일 잘 나가는 철혈기계', from: '기계공학부'),
    // 글. https://namu.wiki/w/연세대학교/학부/공과대학
    SchoolWord('비상하라 컴과 5반', from: '컴퓨터과학과'),
    // 글. https://namu.wiki/w/연세대학교/학부/공과대학
    SchoolWord('클라스가 다른 무한 8반', from: '산업공학과'),
    // 글. https://namu.wiki/w/연세대학교/학부/공과대학
    SchoolWord('우리가 누구 비전 식스!', from: '전기전자공학부'),
    // 글. https://namu.wiki/w/연세대학교/학부/공과대학
    SchoolWord('잘나가는 아시비', from: '건축공학과'),
    // 글. https://namu.wiki/w/연세대학교/학부/공과대학
    SchoolWord('불멸 도시', from: '도시공학과'),
    // 글. https://namu.wiki/w/연세대학교/FM
    SchoolWord('그 중에서 제일 잘나가는 수학', from: '수학과'),
    // 글. https://namu.wiki/w/연세대학교/FM
    SchoolWord('그 중에서 가장 빠른 광속 물리', from: '물리학과'),
    // 글. https://namu.wiki/w/연세대학교/FM
    SchoolWord('그 중에서 제일 빛나는 반짝반짝 천문우주', from: '천문우주학과'),
    // 글. https://namu.wiki/w/연세대학교/FM
    SchoolWord('작렬하라 화학과 파이어', from: '화학과'),
    // 글. https://namu.wiki/w/연세대학교/FM
    SchoolWord('폭풍 대기', from: '대기과학과'),
    // 글. https://namu.wiki/w/연세대학교/FM
    SchoolWord('21세기를 주도하는 첨단 생공', from: '생명공학과'),
  ],
  '고려대': [
    // 공식. https://www.korea.edu/user/university/upload/rule/egovtemp_202209051020314050.pdf
    SchoolWord('자유·정의·진리'),
    // 공식. https://www.insight.co.kr/news/476517
    SchoolWord('너의 젊음을 고대에 걸어라, 고대는 너에게 세계를 걸겠다'),
    // 공식. http://www.kunews.ac.kr/news/articleView.html?idxno=6688
    SchoolWord('민족고대'),
    // 글. https://namu.wiki/w/고려대학교/학부/이과대학
    SchoolWord('자주이과대', from: '이과대학'),
    // 글. https://namu.wiki/w/고려대학교/학부/생명과학대학
    SchoolWord('자주생명', from: '생명과학대학'),
    // 글. https://namu.wiki/w/고려대학교/학부/정보대학
    SchoolWord('첨단정보', from: '정보대학'),
    // 공식. http://www.kunews.ac.kr/news/articleView.html?idxno=6688
    SchoolWord('녹두문대', from: '문과대학'),
    // 공식. http://www.kunews.ac.kr/news/articleView.html?idxno=6688
    SchoolWord('호안정대', from: '정경대학'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('애국경영', from: '경영대학'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('청년사대', from: '사범대학'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('호혈의대', from: '의과대학'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('미래보과', from: '보건과학대학'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('무한국제', from: '국제학부'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('막강언론', from: '미디어학부'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('창조미대', from: '디자인조형학부'),
    // 글. https://namu.wiki/w/고려대학교/학부
    SchoolWord('극강물리', from: '물리학과'),
    // 글. https://namu.wiki/w/고려대학교/학부/생명과학대학
    SchoolWord('혁신과학', from: '생명과학부'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('막강식경', from: '식품자원경제학과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('불멸생공', from: '생명공학부'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('수호환경', from: '환경생태공학부'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('전진식과', from: '식품공학과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('자주수교', from: '수학교육과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('정예컴교', from: '컴퓨터교육과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('단결영교', from: '영어교육과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('막강체교', from: '체육교육과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('실천국교', from: '국어교육과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('자주교육', from: '교육학과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('불패한문', from: '한문학과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('역사의 주인 한국사학과', from: '한국사학과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('열혈중문', from: '중어중문학과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('자주서문', from: '서어서문학과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('자주언어', from: '언어학과'),
    // 글. https://m.cafe.daum.net/prideKU/Hszm/1
    SchoolWord('자주일문', from: '일어일문학과'),
  ],
  '서강대': [
    // 공식. https://wwwe.sogang.ac.kr/wwwe/symbols.html
    SchoolWord('진리에 순종하라 (Obedire Veritati)'),
    // 공식. https://www.insight.co.kr/news/476517
    SchoolWord('그대 서강의 자랑이듯, 서강 그대의 자랑이어라'),
    // 글. https://orbi.kr/00072095837
    SchoolWord('청년서강'),
    // 글. https://namu.wiki/w/서강대학교/학부/공과대학
    SchoolWord('무적공대', from: '공과대학'),
    // 글. https://orbi.kr/00072095837
    SchoolWord('창조자연', from: '자연과학대학'),
    // 글. https://namu.wiki/w/서강대학교/학부/경제대학
    SchoolWord('자주경상', from: '경제대학'),
    // 글. https://namu.wiki/w/서강대학교/학부/공과대학
    SchoolWord('힘찬전자', from: '전자공학과'),
    // 글. https://namu.wiki/w/서강대학교/학부/공과대학
    SchoolWord('폭발화공', from: '화공생명공학과'),
    // 글. https://namu.wiki/w/서강대학교/학부/공과대학
    SchoolWord('돌풍기계', from: '기계공학과'),
    // 글. https://namu.wiki/w/서강대학교/학부/공과대학
    SchoolWord('선봉시반', from: '시스템반도체공학과'),
    // 글. https://namu.wiki/w/서강대학교/학부/공과대학
    SchoolWord('날자컴퓨터', from: '컴퓨터공학과'),
    // 글. https://orbi.kr/00072095837
    SchoolWord('진리수학', from: '수학과'),
    // 글. https://orbi.kr/00072095837
    SchoolWord('빅뱅물리', from: '물리학과'),
    // 글. https://orbi.kr/00072095837
    SchoolWord('열정화학', from: '화학과'),
    // 글. https://orbi.kr/00072095837
    SchoolWord('힘찬생명', from: '생명과학과'),
    // 글. https://orbi.kr/00072095837
    SchoolWord('융합자전', from: 'SCIENCE기반자유전공학부'),
  ],
  '성균관대': [
    // 공식. https://www.skku.edu/skku/about/s620/sub04_01.do
    SchoolWord('수기치인(修己治人)'),
    // 공식. https://www.skku.edu/skku/about/s620/sub04_01.do
    SchoolWord('인의예지(仁義禮智)'),
    // 글. https://orbi.kr/00070041434
    SchoolWord('민족성대'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('천하공대', from: '공과대학'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('지존자과', from: '자연과학대학'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('열혈소프트', from: '소프트웨어대학'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('단결생공', from: '생명공학대학'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('선봉화공', from: '화학공학부'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('선진고분자', from: '고분자공학과'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('비상신소재', from: '신소재공학부'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('정역기계', from: '기계공학부'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('강철토목', from: '건설환경공학부'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('불꽃시스템', from: '시스템경영공학과'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('창조건축', from: '건축학과'),
    // 글. https://namu.wiki/w/성균관대학교/학부
    SchoolWord('낭만조경', from: '조경학과'),
  ],
  '중앙대': [
    // 공식. https://www.imaeil.com/page/view/2026122214190820031
    SchoolWord('의에 죽고 참에 살자'),
    // 글. https://orbi.kr/00018148458
    SchoolWord('당신의 가능성에 중앙 100년의 가치를 더합니다'),
    // 공식. http://www.kunews.ac.kr/news/articleView.html?idxno=6688
    SchoolWord('통일공대', from: '공과대학'),
  ],
  '경희대': [
    // 글. https://orbi.kr/00024283941
    SchoolWord('그대, 살아 숨쉬는 한 경희의 이름으로 전진하라'),
    // 글. https://orbi.kr/00070041434
    SchoolWord('자주경희'),
    // 글. https://namu.wiki/w/경희대학교/학부/공과대학
    SchoolWord('강철공대', from: '공과대학'),
    // 글. https://namu.wiki/w/경희대학교/학부/전자정보대학
    SchoolWord('통일전정', from: '전자정보대학'),
    // 글. https://namu.wiki/w/경희대학교/학부/이과대학
    SchoolWord('청년이과', from: '이과대학'),
    // 글. https://namu.wiki/w/경희대학교/학부
    SchoolWord('무적기계', from: '기계공학과'),
    // 글. https://namu.wiki/w/경희대학교/학부
    SchoolWord('활화산공', from: '산업경영공학과'),
    // 글. https://namu.wiki/w/경희대학교/학부
    SchoolWord('열정화공', from: '화학공학과'),
    // 글. https://namu.wiki/w/경희대학교/학부
    SchoolWord('혁신정전신', from: '정보전자신소재공학과'),
    // 글. https://namu.wiki/w/경희대학교/학부
    SchoolWord('토목은! 하나다!', from: '사회기반시스템공학과'),
    // 글. https://namu.wiki/w/경희대학교/학부
    SchoolWord('최강전자', from: '전자공학과'),
    // 글. https://namu.wiki/w/경희대학교/학부
    SchoolWord('혁신생체', from: '생체의공학과'),
    // 글. https://orbi.kr/00066332786
    SchoolWord('전진수학', from: '수학과'),
  ],
  '한국외대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0061334
    SchoolWord('진리·평화·창조'),
    // 글. https://thewiki.kr/w/외대
    SchoolWord('외대를 만나면 세계가 보인다'),
    // 글. https://orbi.kr/00070041434
    SchoolWord('애국외대'),
  ],
  '서울시립대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0028021
    SchoolWord('진리·창조·봉사'),
    // 공식. https://www.uos.ac.kr/html/prom/newsletter_vol_79/index.html
    SchoolWord('그대, 서울과 시대를 밝히는 별이 되어라!'),
  ],
  '건국대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0001964
    SchoolWord('성(誠)·신(信)·의(義)'),
    // 글. https://m.cafe.daum.net/posthoolis/JA3x/47492
    SchoolWord('민족건대'),
  ],
  '동국대': [
    // 공식. https://dhnews.co.kr/news/view/179515937638618
    SchoolWord('지혜·자비·정진'),
    // 글. https://m.cafe.daum.net/posthoolis/JA3x/47492
    SchoolWord('민족동국'),
  ],
  '홍익대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0064337
    SchoolWord('자주·창조·협동'),
    // 글. https://m.cafe.daum.net/posthoolis/JA3x/47492
    SchoolWord('단결홍익'),
  ],
  '국민대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0006295
    SchoolWord('이교위가(以校爲家)'),
    // 글. https://encykorea.aks.ac.kr/Article/E0006295
    SchoolWord('사필귀정(事必歸正)'),
    // 공식. https://www.insight.co.kr/news/1726
    SchoolWord('21세기 글로벌 시티즌을 양성하는 국민대학교'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('자주국민'),
  ],
  '숭실대': [
    // 공식. https://dhnews.co.kr/news/view/179511523773951
    SchoolWord('진리와 봉사'),
    // 글. https://orbi.kr/00070041434
    SchoolWord('민족숭실'),
    // 글. https://namu.wiki/w/숭실대학교/학부/공과대학
    SchoolWord('무적기계', from: '기계공학부'),
  ],
  '세종대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0029864
    SchoolWord('덕성·창의·봉사·실천'),
    // 공식. https://www.insight.co.kr/news/1726
    SchoolWord('넓은 세계로 나를 이끄는 세종대학교'),
  ],
  '단국대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0013535
    SchoolWord('진리·봉사'),
  ],
  '광운대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0005196
    SchoolWord('참빛'),
    // 공식. https://www.insight.co.kr/news/1726
    SchoolWord('세계 최고 글로벌 IT 명문대학'),
    // 글. https://namu.wiki/w/광운대학교/학부/전자정보공과대학
    SchoolWord('최강전자', from: '전자공학과'),
  ],
  '명지대': [
    // 공식. https://mju.ac.kr/mjukr/2153/subview.do
    SchoolWord('사랑·진리·봉사'),
    // 공식. https://www.insight.co.kr/news/1726
    SchoolWord('명지대학교는 나무처럼 늘 푸른 마음으로 사람을 키웁니다.'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('강철명지'),
  ],
  '상명대': [
    // 공식. https://www.smu.ac.kr/kor/intro/whySangmyung.do
    SchoolWord('진리·정의·사랑'),
    // 글. https://encykorea.aks.ac.kr/Article/E0027074
    SchoolWord('참된 지도자가 되라, 믿음의 지도자가 되라, 창의적인 지도자가 되라'),
  ],
  '가톨릭대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0000390
    SchoolWord('진리·사랑·봉사'),
  ],
  '이화여대': [
    // 공식. https://ewha.ac.kr/ewhaen/intro/motto.do
    SchoolWord('진·선·미'),
    // 공식. https://www.insight.co.kr/news/476517
    SchoolWord('세상은 이화에게 물었고, 이화는 그대를 답했다'),
    // 공식. https://www.insight.co.kr/news/1726
    SchoolWord('이화! 즐겁게 세상을 흔들어라.'),
  ],
  '숙명여대': [
    // 글. https://m.cafe.daum.net/posthoolis/JA3x/47492
    SchoolWord('전진숙명'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('미래주도 공과대학', from: '공과대학'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('자주혁신 이과대학', from: '이과대학'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('존엄화생공', from: '화공생명공학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('만능기초공', from: '기초공학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('감성기술IT공학', from: '인공지능공학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('기술혁명소프트웨어', from: '소프트웨어학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('비상전자', from: '지능형전자시스템전공'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('막강기계', from: '기계시스템학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('창조물리', from: '신소재물리전공'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('진리화학', from: '화학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('진보생명', from: '생명시스템학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('통일수학', from: '수학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('정진통계', from: '통계학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('으뜸국문', from: '한국어문학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('한뜻프문', from: '프랑스언어문화학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('최강독문', from: '독일언어문화학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('막강일본', from: '일본학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('전진중문', from: '중어중문학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('일류역사', from: '역사문화학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('열린문정', from: '문헌정보학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('열혈문광', from: '문화관광학전공'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('최강영문', from: '영어영문학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('인간사랑행정', from: '행정학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('인애사심', from: '사회심리학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('소통소경', from: '소비자경제학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('창조홍광', from: '홍보광고학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('자유미디어', from: '미디어학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('혁신경영', from: '경영학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('비전글협', from: '글로벌협력전공'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('창조앙트', from: '앙트러프러너십전공'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('대세아복', from: '아동복지학부'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('매력가경', from: '가족자원경영학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('비상의류', from: '의류학과'),
    // 글. https://orbi.kr/00062109328
    SchoolWord('도약식영', from: '식품영양학과'),
  ],
  '서울과기대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0028008
    SchoolWord('성실·창의·협동'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('민족자주'),
  ],
  '한국항공대': [
    // 글. https://orbi.kr/00018148458
    SchoolWord('하늘을 향한 꿈, 열정, 도전'),
    // 공식. https://www.etnews.com/20260409000238
    SchoolWord('하늘을 경영하라', from: '항공경영전공'),
  ],
  '인하대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0047121
    SchoolWord('진(眞)'),
    // 글. https://m.cafe.daum.net/posthoolis/JA3x/47492
    SchoolWord('청년인하'),
  ],
  '인천대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0047073
    SchoolWord('건강한 신체와 정신의 함양, 적성기술의 연마, 인류문화에 공헌'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('민족인천'),
  ],
  '아주대': [
    // 공식. https://ajou.ac.kr/kr/intro/idea.do
    SchoolWord('인간존중·실사구시·세계일가'),
    // 글. https://m.cafe.daum.net/posthoolis/JA3x/47492
    SchoolWord('통일아주'),
  ],
  '가천대': [
    // 공식. https://www.dhnews.co.kr/news/view/1065574635576485
    SchoolWord('박애·봉사·애국'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('애국가천'),
  ],
  '한국공학대': [
    // 공식. https://www.tukorea.ac.kr/tukorea/1067/subview.do
    SchoolWord('실사구시(實事求是)'),
    // 글. https://namu.wiki/w/한국공학대학교
    SchoolWord('누군가 그대에게 미래를 묻는다면, 그대가 곧 미래라고 답하라'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('통일한국공대'),
  ],
  '한국기술교육대': [
    // 공식. https://dhnews.co.kr/news/view/179523833455305
    SchoolWord('실사구시(實事求是)'),
  ],
  'KAIST': [
    // 공식. https://www.seoulfn.com/news/articleView.html?idxno=412780
    SchoolWord('창의·도전·배려'),
    // 글. https://orbi.kr/00018148458
    SchoolWord('세상의 중심에서, 세상을 바꾼다'),
  ],
  'POSTECH': [
    // 글. https://encykorea.aks.ac.kr/Article/E0060209
    SchoolWord('성실·창의·진취'),
    // 공식. https://www.insight.co.kr/news/1726
    SchoolWord('과학과 국가와 미래를 선도하는 POSTECH'),
    // 글. https://namu.wiki/w/포항공과대학교
    SchoolWord('불꽃화공', from: '화학공학과'),
    // 글. https://namu.wiki/w/포항공과대학교
    SchoolWord('싸인! 코싸인! 탄젠트! 얍!', from: '수학과'),
    // 글. https://namu.wiki/w/포항공과대학교
    SchoolWord('케미케미케미칼, 폭발!', from: '화학과'),
  ],
  'UNIST': [
    // 공식. https://unist.ac.kr/about-unist/unist-identity
    SchoolWord('First in Change'),
  ],
  'GIST': [
    // 공식. https://m.etnews.com/20190729000354
    SchoolWord('We Are GIST'),
  ],
  '부산대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0024226
    SchoolWord('진리·자유·봉사'),
  ],
  '경북대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0002465
    SchoolWord('진리·긍지·봉사'),
    // 공식. https://www.hankyung.com/article/202512299990h
    SchoolWord('진리 위에 세워진 그대, 세계의 첨성이 되리라'),
    // 공식. https://www.hankyung.com/article/202512299990h
    SchoolWord('첨성의 빛, 80년을 넘어 100년으로'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('민족경대'),
  ],
  '전남대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0049318
    SchoolWord('진리·창조·봉사'),
    // 공식. https://www.jnu.ac.kr/Data/tmfiles/Down/introduction/Brochure2018_ko.pdf
    SchoolWord('진리로 행복한 세상을 밝힌다'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('민족전대'),
  ],
  '충남대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0058106
    SchoolWord('창의·개발·봉사'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('민족충대'),
  ],
  '충북대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0058147
    SchoolWord('진리·정의·개척'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('민족충대'),
  ],
  '전북대': [
    // 공식. https://dhnews.co.kr/news/view/1065595831450761
    SchoolWord('자유·정의·창조'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('애국전대'),
  ],
  '강원대': [
    // 공식. https://www.hangyo.com/mobile/article.html?no=100708
    SchoolWord('실사구시(實事求是)'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('애국강대'),
  ],
  '경상국립대': [
    // 공식. https://knnews.co.kr/news/articleView.php?idxno=1260875
    SchoolWord('개척정신'),
    // 글. https://namu.wiki/w/FM(자기소개)
    SchoolWord('민족경상'),
  ],
  '부경대': [
    // 글. https://encykorea.aks.ac.kr/Article/E0024091
    SchoolWord('미래를 우리 손으로'),
  ],
  '울산대': [
    // 공식. https://dhnews.co.kr/news/view/179517277868741
    SchoolWord('진리·자주·봉사'),
  ],
};
