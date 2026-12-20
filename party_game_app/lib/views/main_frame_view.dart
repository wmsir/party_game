import 'package:flutter/services.dart';
import '../games/core/models/game_player.dart';
import '../providers/room_provider.dart';
import 'room/game_room_lobby_view.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/constants/app_colors.dart';
import '../providers/chat_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/auth_provider.dart';
import 'chat/chat_square_view.dart';
import 'chat/widgets/interactive_throw_overlay.dart';
import 'profile/dressing_shop_view.dart';
import 'friends/friends_view.dart';
import 'hall/party_hall_view.dart';
import 'profile/profile_view.dart';
import 'widgets/mini_room_floating_widget.dart';
import '../models/chat_message_model.dart';
import '../services/friend_service.dart';
import '../services/socket_service.dart';

class MainFrameView extends StatefulWidget {
  const MainFrameView({super.key});

  @override
  State<MainFrameView> createState() => _MainFrameViewState();
}

class _MainFrameViewState extends State<MainFrameView> with WidgetsBindingObserver {
  String _lastCheckedClipboard = '';
  bool _hasCheckedInitialClipboard = false;
  int _currentIndex = 0;
  DateTime? _lastBackPressedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = Provider.of<AuthProvider>(context, listen: false);
      final myUser = auth.user;
      if (myUser != null && myUser.id.isNotEmpty) {
        Provider.of<FriendProvider>(context, listen: false).refresh(myUser.id);
        FriendService().setAppBackgrounded(false);
        SocketService().onAppResumed(userId: myUser.id, nickname: myUser.nickname);
      }
      final chatProv = Provider.of<ChatProvider>(context, listen: false);
      chatProv.setAppBackgrounded(false);
      chatProv.syncRecentBroadcasts();
      if (!_hasCheckedInitialClipboard) {
        _hasCheckedInitialClipboard = true;
        _checkClipboardForRoomInvite();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      SocketService().onAppPaused();
      FriendService().setAppBackgrounded(true);
      try {
        Provider.of<ChatProvider>(context, listen: false).setAppBackgrounded(true);
      } catch (_) {}
    } else if (state == AppLifecycleState.resumed) {
      // 不在每次 resumed 时无条件读取系统剪贴板，避免反复弹出系统隐私提示
      try {
        final auth = Provider.of<AuthProvider>(context, listen: false);
        final myUser = auth.user;
        FriendService().setAppBackgrounded(false);
        if (myUser != null && myUser.id.isNotEmpty) {
          SocketService().onAppResumed(userId: myUser.id, nickname: myUser.nickname);
        } else {
          SocketService().onAppResumed();
        }
        final chatProv = Provider.of<ChatProvider>(context, listen: false);
        chatProv.setAppBackgrounded(false);
        chatProv.syncRecentBroadcasts();
      } catch (_) {}
    }
  }

  Future<void> _checkClipboardForRoomInvite() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty || text == _lastCheckedClipboard) return;

      final regRoomCode = RegExp(r'房间【([0-9a-zA-Z]{3,8})】');
      final regRoomUrl = RegExp(r'roomId=([0-9a-zA-Z]{3,8})');
      String? roomCode;

      final m1 = regRoomCode.firstMatch(text);
      if (m1 != null) {
        roomCode = m1.group(1);
      } else {
        final m2 = regRoomUrl.firstMatch(text);
        if (m2 != null) roomCode = m2.group(1);
      }

      if (roomCode != null && roomCode.isNotEmpty) {
        _lastCheckedClipboard = text;
        if (!mounted) return;
        _showInviteJoinDialog(roomCode);
      }
    } catch (_) {}
  }

  void _showInviteJoinDialog(String roomCode) {
    showDialog(
      context: context,
      builder: (ctx) {
        final isDark = AppColors.isDarkMode(ctx);
        final titleAccent = isDark ? AppColors.darkAccent : AppColors.accent;
        final primaryColor = isDark ? AppColors.darkPrimary : AppColors.primary;
        return AlertDialog(
          backgroundColor: AppColors.adaptiveCard(ctx),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Text('🎮 ', style: TextStyle(fontSize: 20)),
              Text(
                '检测到组局开黑口令',
                style: TextStyle(
                  color: titleAccent,
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '好友通过微信/QQ向您发送了开黑邀请：',
                style: TextStyle(color: AppColors.adaptiveTextSecondary(ctx), fontSize: 13),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: titleAccent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: titleAccent.withValues(alpha: 0.5)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '房间号',
                      style: TextStyle(color: AppColors.adaptiveTextSecondary(ctx), fontSize: 12),
                    ),
                    Text(
                      roomCode,
                      style: TextStyle(
                        color: isDark ? const Color(0xFFFEF08A) : AppColors.primaryDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              child: Text('稍后再说', style: TextStyle(color: AppColors.adaptiveTextMuted(ctx))),
              onPressed: () => Navigator.pop(ctx),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryColor,
                foregroundColor: isDark ? AppColors.darkBg : Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: const Text('立即加入房间', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () {
                Navigator.pop(ctx);
                _joinRoomDirect(roomCode);
              },
            ),
          ],
        );
      },
    );
  }

  void _joinRoomDirect(String roomCode) {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final roomProv = Provider.of<RoomProvider>(context, listen: false);
    final user = auth.user;
    final me = GamePlayer(
      id: user?.id ?? 'guest_${DateTime.now().millisecondsSinceEpoch}',
      name: user?.nickname ?? '开黑玩家',
      avatar: user?.avatar ?? '🦊',
    );

    try {
      final room = roomProv.joinRoomByCode(roomCode, me);
      if (room != null) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => GameRoomLobbyView(room: room),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('加入房间【$roomCode】失败，可能房间已满或号码有误')),
        );
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('加入房间失败: $e')),
      );
    }
  }

  final List<Widget> _pages = const [
    PartyHallView(),
    ChatSquareView(),
    DressingShopView(),
    FriendsView(),
    ProfileView(),
  ];

  void _onNavSelected(int idx) {
    HapticFeedback.selectionClick();
    setState(() => _currentIndex = idx);
    if (idx == 3) {
      final myUser = Provider.of<AuthProvider>(context, listen: false).user;
      if (myUser != null && myUser.id.isNotEmpty) {
        Provider.of<FriendProvider>(context, listen: false).refresh(myUser.id);
      }
    }
  }

  Widget _buildSocketStatusBanner() {
    return ValueListenableBuilder<SocketStatus>(
      valueListenable: SocketService().statusNotifier,
      builder: (context, status, _) {
        if (status != SocketStatus.reconnecting) {
          return const SizedBox.shrink();
        }
        return Material(
          color: const Color(0xFFF59E0B),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: [
                  const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '网络波动，正在自动重连在线大厅...',
                      style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      final user = Provider.of<AuthProvider>(context, listen: false).user;
                      SocketService().onAppResumed(userId: user?.id, nickname: user?.nickname);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        '立即重连',
                        style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDarkMode(context);
    final primaryColor = isDark ? AppColors.darkPrimary : AppColors.primary;
    final cardBg = AppColors.adaptiveCard(context);
    final borderColor = AppColors.adaptiveBorder(context);
    final mutedColor = AppColors.adaptiveTextMuted(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 720;

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_currentIndex != 0) {
              _onNavSelected(0);
              return;
            }
            final now = DateTime.now();
            if (_lastBackPressedAt == null ||
                now.difference(_lastBackPressedAt!) > const Duration(seconds: 2)) {
              _lastBackPressedAt = now;
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(
                    content: Text('再按一次返回键退出聚会桌游吧'),
                    duration: Duration(seconds: 2),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              return;
            }
            SystemNavigator.pop();
          },
          child: Stack(
          children: [
            Scaffold(
              backgroundColor: AppColors.adaptiveBg(context),
              body: Column(
                children: [
                  _buildSocketStatusBanner(),
                  Expanded(
                    child: isWide
                        ? Row(
                            children: [
                              SafeArea(
                                right: false,
                                child: Selector<FriendProvider, int>(
                                  selector: (_, fp) => fp.totalUnreadCount,
                                  builder: (_, unreadFriends, __) => NavigationRail(
                                    selectedIndex: _currentIndex,
                                    onDestinationSelected: _onNavSelected,
                                    backgroundColor: cardBg,
                                    useIndicator: true,
                                    indicatorColor: primaryColor.withValues(alpha: 0.14),
                                    labelType: NavigationRailLabelType.all,
                                    leading: Padding(
                                      padding: const EdgeInsets.only(top: 12, bottom: 10),
                                      child: Column(
                                        children: [
                                          Container(
                                            width: 40,
                                            height: 40,
                                            decoration: BoxDecoration(
                                              gradient: const LinearGradient(
                                                colors: [AppColors.primary, AppColors.accent],
                                                begin: Alignment.topLeft,
                                                end: Alignment.bottomRight,
                                              ),
                                              borderRadius: BorderRadius.circular(12),
                                            ),
                                            alignment: Alignment.center,
                                            child: const Text('🎲', style: TextStyle(fontSize: 20)),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '聚会吧',
                                            style: TextStyle(
                                              color: primaryColor,
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    selectedIconTheme: IconThemeData(color: primaryColor),
                                    unselectedIconTheme: IconThemeData(color: mutedColor),
                                    selectedLabelTextStyle: TextStyle(
                                      color: primaryColor,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    unselectedLabelTextStyle: TextStyle(
                                      color: mutedColor,
                                      fontSize: 12,
                                    ),
                                    destinations: [
                                      const NavigationRailDestination(
                                        icon: Icon(Icons.casino_outlined),
                                        selectedIcon: Icon(Icons.casino),
                                        label: Text('大厅'),
                                      ),
                                      const NavigationRailDestination(
                                        icon: Icon(Icons.chat_bubble_outline),
                                        selectedIcon: Icon(Icons.chat_bubble),
                                        label: Text('广场'),
                                      ),
                                      const NavigationRailDestination(
                                        icon: Icon(Icons.storefront_outlined),
                                        selectedIcon: Icon(Icons.storefront),
                                        label: Text('商城'),
                                      ),
                                      NavigationRailDestination(
                                        icon: Badge(
                                          isLabelVisible: unreadFriends > 0,
                                          label: Text('$unreadFriends'),
                                          backgroundColor: AppColors.secondary,
                                          child: const Icon(Icons.people_alt_outlined),
                                        ),
                                        selectedIcon: Badge(
                                          isLabelVisible: unreadFriends > 0,
                                          label: Text('$unreadFriends'),
                                          backgroundColor: AppColors.secondary,
                                          child: const Icon(Icons.people_alt),
                                        ),
                                        label: const Text('好友'),
                                      ),
                                      const NavigationRailDestination(
                                        icon: Icon(Icons.person_outline),
                                        selectedIcon: Icon(Icons.person),
                                        label: Text('我的'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              VerticalDivider(thickness: 1, width: 1, color: borderColor),
                              Expanded(
                                child: IndexedStack(
                                  index: _currentIndex,
                                  children: _pages,
                                ),
                              ),
                            ],
                          )
                        : IndexedStack(
                            index: _currentIndex,
                            children: _pages,
                          ),
                  ),
                ],
              ),
              bottomNavigationBar: isWide
                  ? null
                  : Container(
                      decoration: BoxDecoration(
                        color: cardBg,
                        border: Border(top: BorderSide(color: borderColor, width: 0.8)),
                        boxShadow: [
                          BoxShadow(
                            color: isDark ? AppColors.darkShadow : AppColors.shadow,
                            blurRadius: 8,
                            offset: const Offset(0, -2),
                          ),
                        ],
                      ),
                      child: Selector<FriendProvider, int>(
                        selector: (_, fp) => fp.totalUnreadCount,
                        builder: (_, unreadFriends, __) => NavigationBar(
                          height: 66,
                          selectedIndex: _currentIndex,
                          onDestinationSelected: _onNavSelected,
                          backgroundColor: cardBg,
                          indicatorColor: primaryColor.withValues(alpha: 0.14),
                          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                          destinations: [
                            const NavigationDestination(
                              icon: Icon(Icons.casino_outlined),
                              selectedIcon: Icon(Icons.casino),
                              label: '大厅',
                            ),
                            const NavigationDestination(
                              icon: Icon(Icons.chat_bubble_outline),
                              selectedIcon: Icon(Icons.chat_bubble),
                              label: '广场',
                            ),
                            const NavigationDestination(
                              icon: Icon(Icons.storefront_outlined),
                              selectedIcon: Icon(Icons.storefront),
                              label: '商城',
                            ),
                            NavigationDestination(
                              icon: Badge(
                                isLabelVisible: unreadFriends > 0,
                                label: Text('$unreadFriends'),
                                backgroundColor: AppColors.secondary,
                                child: const Icon(Icons.people_alt_outlined),
                              ),
                              selectedIcon: Badge(
                                isLabelVisible: unreadFriends > 0,
                                label: Text('$unreadFriends'),
                                backgroundColor: AppColors.secondary,
                                child: const Icon(Icons.people_alt),
                              ),
                              label: '好友',
                            ),
                            const NavigationDestination(
                              icon: Icon(Icons.person_outline),
                              selectedIcon: Icon(Icons.person),
                              label: '我的',
                            ),
                          ],
                        ),
                      ),
                    ),
            ),

            // 全局全服盛典特效层 (使用 Selector 精准监听，避免普通聊天导致主框架整树重建)
            Selector<ChatProvider, ChatMessageModel?>(
              selector: (_, cp) => cp.lastThrowEvent,
              builder: (ctx, throwEvent, _) {
                if (throwEvent == null || !throwEvent.isGlobal) {
                  return const SizedBox.shrink();
                }
                return Positioned.fill(
                  child: InteractiveThrowOverlay(
                    event: throwEvent,
                    onComplete: () {
                      ctx.read<ChatProvider>().clearThrowEvent();
                    },
                  ),
                );
              },
            ),

            // 全局常驻最小化房间悬浮挂件 (点击可随时重返正在进行的对决)
            const MiniRoomFloatingWidget(),
          ],
        ),
        );
      },
    );
  }
}
