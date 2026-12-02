import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'activities_page.dart';
import 'chat_room_page.dart';
import 'chats_page.dart';
import 'create_post_page.dart';
import 'feed_page.dart';
import 'friends_page.dart';
import 'me_page.dart';
import 'search_page.dart';
import 'shop_page.dart';

/// โครงหลักของแอป: แถบบน (ค้นหา/แชทพร้อมแจ้งเตือน) + ปัดซ้าย-ขวาเปลี่ยนหน้า 5 แท็บแบบ IG
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int index = 0;
  late final PageController _pageController;
  bool _openingCreate = false;

  static const _pages = <Widget>[
    FeedPage(),
    FriendsPage(),
    ActivitiesPage(),
    ShopPage(),
    MePage(),
  ];

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: index);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToTab(int i) {
    setState(() => index = i);
    _pageController.animateToPage(
      i,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final unread = s.unreadChatCount;
    final bannerMsg = s.incomingBannerMessage;
    final bannerChatId = s.incomingBannerChatId;

    return Scaffold(
      appBar: AppBar(
        title: const Text('UDVC TW'),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: 'ค้นหา',
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchPage())),
          ),
          IconButton(
            tooltip: 'แชท',
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ChatsPage())),
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.chat_bubble_outline),
                if (unread > 0)
                  Positioned(
                    right: -5,
                    top: -5,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                      decoration: BoxDecoration(
                        color: Colors.redAccent,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 1.5),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        unread > 99 ? '99+' : '$unread',
                        style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: (n) {
              // ปัดขวาสุดที่หน้า Feed เพื่อเปิดหน้าสร้างโพสต์/สตอรี่แบบ IG
              if (index == 0 && !_openingCreate && n is OverscrollNotification && n.overscroll < -24) {
                _openingCreate = true;
                Navigator.push(context, slideFromLeft(const CreatePostPage())).whenComplete(() {
                  _openingCreate = false;
                });
              }
              return false;
            },
            child: PageView(
              controller: _pageController,
              onPageChanged: (i) => setState(() => index = i),
              children: _pages,
            ),
          ),
          // แบนเนอร์แจ้งเตือนข้อความแชทใหม่แบบ Instagram
          if (bannerMsg != null && bannerChatId != null)
            Positioned(
              top: 8,
              left: 12,
              right: 12,
              child: Material(
                elevation: 8,
                borderRadius: BorderRadius.circular(16),
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    final cid = bannerChatId;
                    s.dismissIncomingBanner();
                    Navigator.push(context, MaterialPageRoute(builder: (_) => ChatRoomPage(chatId: cid)));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Row(
                      children: [
                        Avatar(s.pf(bannerMsg.senderId), radius: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 8,
                                    height: 8,
                                    margin: const EdgeInsets.only(right: 6),
                                    decoration: const BoxDecoration(color: kAccent, shape: BoxShape.circle),
                                  ),
                                  Expanded(
                                    child: Text(
                                      s.pf(bannerMsg.senderId).name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                    ),
                                  ),
                                  const Text('เมื่อสักครู่', style: TextStyle(fontSize: 11, color: kAccent)),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                bannerMsg.postId != null
                                    ? '📎 แชร์โพสต์ให้คุณ'
                                    : (bannerMsg.imageUrl != null && bannerMsg.body.isEmpty
                                        ? (isVideoUrl(bannerMsg.imageUrl) ? '🎬 ส่งวิดีโอ' : '📷 ส่งรูปภาพ')
                                        : bannerMsg.body
                                            .replaceFirst(RegExp(r'^\[\[VOICE_URL:[^|\]]+\|\d+:\d+\]\]'), '')
                                            .replaceFirst(RegExp(r'^\[\[VOICE:\d+:\d+\]\]'), '')),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: s.dismissIncomingBanner,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: _goToTab,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Feed'),
          NavigationDestination(icon: Icon(Icons.favorite_border), selectedIcon: Icon(Icons.favorite), label: 'Friends'),
          NavigationDestination(icon: Icon(Icons.event_outlined), selectedIcon: Icon(Icons.event), label: 'กิจกรรม'),
          NavigationDestination(icon: Icon(Icons.storefront_outlined), selectedIcon: Icon(Icons.storefront), label: 'Shop'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'ME'),
        ],
      ),
    );
  }
}
