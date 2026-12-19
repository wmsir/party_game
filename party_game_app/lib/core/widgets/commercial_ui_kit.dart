import 'package:flutter/material.dart';
import '../../l10n/app_localizations.dart';
import '../constants/app_colors.dart';

/// 商业级自适应宽度容器：手机端占满全宽，平板/桌面端优雅居中并限制最大阅读宽度
class ResponsiveContentFrame extends StatelessWidget {
  final Widget child;
  final double maxWidth;

  const ResponsiveContentFrame({
    super.key,
    required this.child,
    this.maxWidth = 1040,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}

/// 底部抽屉顶部抓手条 (BottomSheet Drag Handle)
class CommercialSheetHandle extends StatelessWidget {
  const CommercialSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 38,
        height: 4,
        margin: const EdgeInsets.only(top: 10, bottom: 10),
        decoration: BoxDecoration(
          color: AppColors.adaptiveBorder(context),
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

/// 商业化统一空状态卡片（带图标、说明、可选快捷短语标签与主操作按钮）
class CommercialEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final List<String>? quickChips;
  final ValueChanged<String>? onChipTap;

  const CommercialEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
    this.quickChips,
    this.onChipTap,
  });

  @override
  Widget build(BuildContext context) {
    final primary = AppColors.adaptivePrimary(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 400),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
          decoration: BoxDecoration(
            color: AppColors.adaptiveCard(context),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.adaptiveBorder(context)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 30, color: primary),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.adaptiveTextPrimary(context),
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.adaptiveTextSecondary(context),
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
              ],
              if (quickChips != null && quickChips!.isNotEmpty && onChipTap != null) ...[
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: quickChips!.map((chip) {
                    return ActionChip(
                      label: Text(
                        chip,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.adaptiveTextPrimary(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      backgroundColor: AppColors.adaptiveElevated(context),
                      side: BorderSide(color: AppColors.adaptiveBorder(context)),
                      onPressed: () => onChipTap!(chip),
                    );
                  }).toList(),
                ),
              ],
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: onAction,
                  child: Text(actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 合规用户服务协议与隐私保护声明弹窗（支持 zh-CN / zh-TW / en 完整法务正文与 17 语种界面切换）
class LegalAgreementDialog extends StatefulWidget {
  final bool isPrivacy;

  const LegalAgreementDialog({super.key, this.isPrivacy = false});

  static Future<void> show(BuildContext context, {bool isPrivacy = false}) {
    return showDialog<void>(
      context: context,
      builder: (_) => LegalAgreementDialog(isPrivacy: isPrivacy),
    );
  }

  /// Resolves any locale code to one of the 3 full legal document locales:
  /// 'zh-CN', 'zh-TW', or 'en' (for English and all other non-Chinese locales).
  static String resolveLegalLocale(String localeCode) {
    final norm = LocaleController.normalizeLocale(localeCode);
    if (norm == 'zh-CN') return 'zh-CN';
    if (norm == 'zh-TW') return 'zh-TW';
    return 'en';
  }

  static String effectiveDateFor(String localeCode) {
    switch (resolveLegalLocale(localeCode)) {
      case 'zh-CN':
        return '2026年12月11日';
      case 'zh-TW':
        return '2026年12月11日';
      default:
        return 'December 11, 2026';
    }
  }

  static List<(String, String)> sectionsFor({
    required bool isPrivacy,
    required String localeCode,
  }) {
    final lang = resolveLegalLocale(localeCode);
    if (isPrivacy) {
      if (lang == 'zh-CN') {
        return const [
          (
            '1. 信息收集与最小必要原则',
            '为保障账号登录、实名安全及多人联机对战体验，我们仅收集您主动提供的账号/手机号、昵称、头像选择与设备基础运行状态，绝不收集与桌游社交无关的敏感隐私信息。',
          ),
          (
            '2. 联机数据与本地存储',
            '您的对局记录、好友消息及装扮资产通过加密通道同步至云端服务器（fwpt.cn）；界面语言、护眼主题、音效与触感震动开关等个人偏好仅保存在本地设备。',
          ),
          (
            '3. 信息共享与安全保护',
            '我们不会向无关第三方出售、出租或非法披露您的个人信息，亦不集成任何侵犯隐私的第三方广告追踪组件。所有账号凭据均采用安全加密传输。',
          ),
          (
            '4. 您的隐私权利与注销通道',
            '您可随时在“个人主页”修改资料、清理本地缓存或通过“永久注销账号”自助删除账号及相关数据；如有隐私咨询或申诉，请联系 admin@fwpt.cn。',
          ),
        ];
      }
      if (lang == 'zh-TW') {
        return const [
          (
            '1. 資訊收集與最小必要原則',
            '為保障帳號登入、安全防護及多人連線對戰體驗，我們僅收集您主動提供的帳號/手機號碼、暱稱、頭像選擇與裝置基礎執行狀態，絕不收集與桌遊社交無關的敏感隱私資訊。',
          ),
          (
            '2. 連線資料與本機儲存',
            '您的對戰紀錄、好友訊息及裝扮資產透過加密通道同步至雲端伺服器（fwpt.cn）；介面語言、護眼主題、音效與震動開關等個人偏好僅儲存於本機裝置。',
          ),
          (
            '3. 資訊共享與安全保護',
            '我們不會向無關第三方出售、出租或非法揭露您的個人資訊，亦不整合任何侵犯隱私的第三方廣告追蹤元件。所有帳號憑證皆採安全加密傳輸。',
          ),
          (
            '4. 您的隱私權利與註銷通道',
            '您可隨時於「個人主頁」修改資料、清理本機快取或透過「永久註銷帳號」自助刪除帳號及相關資料；如有隱私諮詢或申訴，請聯絡 admin@fwpt.cn。',
          ),
        ];
      }
      return const [
        (
          '1. Data Minimization & Collection',
          'To support account sign-in, account security, and real-time multiplayer sessions, PartyGame Club collects only the account/phone identifier, display nickname, avatar choice, and basic runtime status you provide. We never collect unrelated sensitive personal data.',
        ),
        (
          '2. Online Sync & Local Storage',
          'Your match history, friend messages, and cosmetic inventory sync over encrypted channels with our official servers (fwpt.cn). Interface preferences such as language, eye-care theme, sound effects, and haptics are stored locally on your device.',
        ),
        (
          '3. No Third-Party Data Sale & Security',
          'We never sell, rent, or unlawfully disclose your personal information to unrelated third parties, and we include no invasive ad-tracking components. All session credentials are transmitted securely.',
        ),
        (
          '4. Your Rights & Account Deletion',
          'You may update your profile, clear temporary local cache, or permanently delete your account anytime from the Profile page. For privacy inquiries or data requests, contact admin@fwpt.cn.',
        ),
      ];
    }

    if (lang == 'zh-CN') {
      return const [
        (
          '1. 平台服务说明',
          '“聚会桌游吧 (PartyGame Club)”为合法健康的多人互动桌游社交平台，提供大话骰、谁是牛头王、聚会大转盘与谁是卧底等休闲娱乐玩法。',
        ),
        (
          '2. 虚拟道具与金币规则',
          '平台内金币、钻石、VIP 等级与装扮道具仅限聚会桌游吧线上娱乐交互使用，严禁任何形式的线下兑现、赌博或违规交易。',
        ),
        (
          '3. 社区行为准则',
          '请文明友善发言与互动，禁止发布违法违规、骚扰辱骂或外挂作弊信息；违规账号将视情节采取禁言、清空违规内容或封禁处理。',
        ),
        (
          '4. 账号管理与服务联系',
          '请妥善保管账号与密码，您可随时在应用内管理资料或申请永久注销。如遇服务或权益问题，请发送邮件至 admin@fwpt.cn 获取支持。',
        ),
      ];
    }
    if (lang == 'zh-TW') {
      return const [
        (
          '1. 平台服務說明',
          '「聚會桌遊吧 (PartyGame Club)」為合法健康的多人互動桌遊社交平台，提供大話骰、誰是牛頭王、聚會大轉盤與誰是臥底等休閒娛樂玩法。',
        ),
        (
          '2. 虛擬道具與金幣規則',
          '平台內金幣、鑽石、VIP 等級與裝扮道具僅限聚會桌遊吧線上娛樂互動使用，嚴禁任何形式的線下兌現、賭博或違規交易。',
        ),
        (
          '3. 社群行為準則',
          '請文明友善發言與互動，禁止發布違法違規、騷擾辱罵或外掛作弊資訊；違規帳號將視情節採取禁言、清除違規內容或停權處理。',
        ),
        (
          '4. 帳號管理與服務聯絡',
          '請妥善保管帳號與密碼，您可隨時在應用程式內管理資料或申請永久註銷。如遇服務或權益問題，請寄信至 admin@fwpt.cn 取得支援。',
        ),
      ];
    }
    return const [
      (
        '1. Platform Services',
        'PartyGame Club is a wholesome, compliant multiplayer tabletop social platform offering casual party games including Liar\'s Dice, Take 6!, Party Wheel, and Who Is Undercover.',
      ),
      (
        '2. Virtual Items & Fair Play',
        'In-app coins, diamonds, VIP tiers, and cosmetic items are solely for online entertainment within PartyGame Club. Any real-money cash-out, gambling, or unauthorized trading is strictly prohibited.',
      ),
      (
        '3. Community Guidelines',
        'Please keep conversations respectful and welcoming. Illegal content, harassment, hate speech, and cheating or exploits are prohibited and may result in muting or account suspension.',
      ),
      (
        '4. Account Management & Support',
        'Please keep your account credentials secure. You can edit your profile or permanently delete your account anytime in-app. For service inquiries, contact admin@fwpt.cn.',
      ),
    ];
  }

  @override
  State<LegalAgreementDialog> createState() => _LegalAgreementDialogState();
}

class _LegalAgreementDialogState extends State<LegalAgreementDialog> {
  late bool _showingPrivacy;

  @override
  void initState() {
    super.initState();
    _showingPrivacy = widget.isPrivacy;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = LocaleController.instance;
    final localeCode = l10n.localeCode;
    final primary = AppColors.adaptivePrimary(context);
    final title = _showingPrivacy
        ? '🛡️ ${l10n.t('legalPrivacyPolicy')}'
        : '📜 ${l10n.t('legalTermsOfService')}';
    final sections = LegalAgreementDialog.sectionsFor(
      isPrivacy: _showingPrivacy,
      localeCode: localeCode,
    );
    final effectiveDate = LegalAgreementDialog.effectiveDateFor(localeCode);

    return AlertDialog(
      backgroundColor: AppColors.adaptiveCard(context),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: TextStyle(
              color: AppColors.adaptiveTextPrimary(context),
              fontWeight: FontWeight.bold,
              fontSize: 17,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: AppColors.adaptiveBgDark(context),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.adaptiveBorder(context)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _buildTabButton(
                    context: context,
                    label: l10n.t('legalTermsOfService'),
                    selected: !_showingPrivacy,
                    primary: primary,
                    onTap: () => setState(() => _showingPrivacy = false),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _buildTabButton(
                    context: context,
                    label: l10n.t('legalPrivacyPolicy'),
                    selected: _showingPrivacy,
                    primary: primary,
                    onTap: () => setState(() => _showingPrivacy = true),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 440,
          maxHeight: MediaQuery.sizeOf(context).height * 0.52,
        ),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ...sections.map((sec) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sec.$1,
                        style: TextStyle(
                          color: primary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        sec.$2,
                        style: TextStyle(
                          color: AppColors.adaptiveTextSecondary(context),
                          fontSize: 12.5,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ),
                );
              }),
              const Divider(height: 16),
              Text(
                '${l10n.t('legalEffectiveDateLabel')}: $effectiveDate · ${l10n.t('legalSupportContactLabel')}: admin@fwpt.cn',
                style: TextStyle(
                  color: AppColors.adaptiveTextMuted(context),
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.t('legalAcknowledge')),
        ),
      ],
    );
  }

  Widget _buildTabButton({
    required BuildContext context,
    required String label,
    required bool selected,
    required Color primary,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? Colors.white : AppColors.adaptiveTextSecondary(context),
            fontSize: 12,
            fontWeight: selected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
