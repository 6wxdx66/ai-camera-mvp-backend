import 'dart:math';

/// 完全离线的 Mock 数据。
///
/// App 默认使用这个文件，不需要后端、不需要网络、不需要开电脑。
/// 以后接真实 AI 时，把 main.dart 里的 kUseLocalMock 改成 false，
/// 就会走原来的 HTTP 接口。
class LocalMock {
  static final Random _random = Random();

  /// 模拟一次分析，随机返回人像、风景或美食。
  static Future<Map<String, dynamic>> analyze() async {
    // 模拟 AI 推理耗时，让界面上的加载动画能显示出来。
    await Future<void>.delayed(const Duration(milliseconds: 350));

    final base = _scenarios[_random.nextInt(_scenarios.length)];
    final result = Map<String, dynamic>.from(base);
    result['score'] = _random.nextInt(101);
    result['session_id'] = 'local_${DateTime.now().millisecondsSinceEpoch}';
    result['mode'] = 'local-mock';
    return result;
  }

  /// 模拟前后对比，不需要上传两张图。
  static Future<Map<String, dynamic>> compare() async {
    await Future<void>.delayed(const Duration(milliseconds: 250));

    final before = 55 + _random.nextInt(31); // 55~85
    final after = min(100, before + 3 + _random.nextInt(13));
    return {
      'score_before': before,
      'score_after': after,
      'improvements': [
        '调整后主体更突出，画面更稳。',
        '光线更均匀，脸部细节更容易看清。',
      ],
      'image_url': '',
    };
  }

  /// 三组内置场景。评分会在 analyze() 里随机生成 0~100。
  static final List<Map<String, dynamic>> _scenarios = [
    {
      'scene': 'portrait',
      'scene_label': '人像',
      'issues': [
        {
          'code': 'backlight',
          'level': 'medium',
          'title': '光线：逆光',
          'detail': '背景比人脸亮，脸容易发黑。请让模特面向窗户或光源。',
        },
        {
          'code': 'subject_left',
          'level': 'medium',
          'title': '构图：主体偏左',
          'detail': '人物偏左，请向右移动半步，把眼睛放在右侧三分线交点。',
        },
      ],
      'suggestions': [
        {
          'action': 'turn_to_light',
          'text': '让模特转身面向窗户或光源，先保证脸部有细节。',
        },
        {
          'action': 'move_right',
          'text': '向右移动半步，把眼睛放在右侧三分线交点附近。',
        },
      ],
      'summary': '人物偏左，逆光也让脸偏暗。先调整光线，再微调构图。',
      'overlay': {
        'image_width': 1000,
        'image_height': 1000,
        'face': {'x': 0.22, 'y': 0.18, 'w': 0.36, 'h': 0.64},
        'thirds': true,
        'horizon_angle': 0.0,
      },
      'image_url': '',
      'explanation': {
        'title': '逆光人像：先保住脸，再保留氛围',
        'summary': '逆光不是越亮越好，先让脸部有细节，再用轮廓光讲氛围。',
        'detail_content':
            '逆光时，背景亮度通常比人脸高很多，相机的自动测光会被亮背景'
            '带走，导致人脸欠曝。最稳的做法是让模特面向光源，或让光从'
            '45° 侧前方照到脸上。如果追求发丝光，可以保留逆光，但一定要'
            '对脸部测光并适当加曝光。先保证眼睛和皮肤有细节，再考虑背景的'
            '高光氛围。',
      },
    },
    {
      'scene': 'landscape',
      'scene_label': '风景',
      'issues': [
        {
          'code': 'sky_overexposed',
          'level': 'medium',
          'title': '光线：天空过曝',
          'detail': '天空比地面亮很多，直接拍容易天空死白。请对天空测光。',
        },
        {
          'code': 'horizon_tilt',
          'level': 'medium',
          'title': '构图：地平线倾斜',
          'detail': '地平线向右倾斜约 4°，请保持手机水平，用网格线对齐。',
        },
      ],
      'suggestions': [
        {
          'action': 'lower_exposure',
          'text': '对天空测光后降低 0.3~0.7EV，保留云层细节。',
        },
        {
          'action': 'level_horizon',
          'text': '打开网格线，让地平线贴住一条横线，再按下快门。',
        },
      ],
      'summary': '天空偏亮，地平线也有点斜。先把手机端平，再压低一点曝光。',
      'overlay': {
        'image_width': 1000,
        'image_height': 1000,
        'face': {'x': 0.06, 'y': 0.30, 'w': 0.88, 'h': 0.50},
        'thirds': true,
        'horizon_angle': 4.0,
      },
      'image_url': '',
      'explanation': {
        'title': '水平线：风景照的稳定器',
        'summary': '风景照里，地平线先要平，再谈三分法。',
        'detail_content':
            '人眼对水平线非常敏感，哪怕只有 2° 的倾斜，也会让画面像要'
            '滑下去。拍摄风景时先打开网格线，让地平线贴住一条横线，'
            '再决定把它放在画面的哪个高度。地平线居中会平均分割画面，'
            '容易呆板；放在下三分之一，天空更开阔；放在上三分之一，'
            '地面细节更多。先校正水平，再做取舍。',
      },
    },
    {
      'scene': 'food',
      'scene_label': '美食',
      'issues': [
        {
          'code': 'top_light',
          'level': 'medium',
          'title': '光线：顶光',
          'detail': '食物下方阴影重，酱汁反光强。请把餐桌移到窗边，用 45° 侧光。',
        },
        {
          'code': 'busy_background',
          'level': 'low',
          'title': '构图：画面太挤',
          'detail': '盘子贴边，纸巾和手机抢视线。移走杂物，给主食留出空间。',
        },
      ],
      'suggestions': [
        {
          'action': 'side_light',
          'text': '把餐桌移到窗边，让光从 45° 侧前方照到食物上。',
        },
        {
          'action': 'clean_scene',
          'text': '移走纸巾和手机，改用 45° 俯拍，前景留出 1/3 桌面。',
        },
      ],
      'summary': '顶光让食物显得扁，画面也有点挤。换到窗边，再清理一下桌面。',
      'overlay': {
        'image_width': 1000,
        'image_height': 1000,
        'face': {'x': 0.20, 'y': 0.28, 'w': 0.60, 'h': 0.52},
        'thirds': true,
        'horizon_angle': 0.0,
      },
      'image_url': '',
      'explanation': {
        'title': '45° 侧光：让食物有立体感',
        'summary': '顶光拍扁，侧光拍出纹理和体积。',
        'detail_content':
            '食物摄影最怕正上方硬光，阴影会压在盘子下面，食材看起来'
            '干瘪。窗边的侧光会让食物表面形成明暗过渡，酱汁有高光，'
            '边缘有阴影，体积感就出来了。拍摄时让光从 45° 侧前方来，'
            '再在暗部放一张白纸补光，阴影不会死黑。角度上，45° 俯拍'
            '比完全俯拍更接近人坐在餐桌前的视角。',
      },
    },
  ];
}
