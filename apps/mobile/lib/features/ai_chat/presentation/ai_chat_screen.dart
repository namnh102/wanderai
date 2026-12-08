import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radius.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/vietnamese_labels.dart';
import '../../../core/widgets/responsive_wrapper.dart';
import '../../map/data/place_model.dart';
import '../../map/providers/map_provider.dart';
import '../../places/data/navigation_service.dart';
import '../../places/presentation/widgets/directions_action_sheet.dart';
import '../../trips/data/on_trip_companion_models.dart';
import '../../trips/data/trip_models.dart';
import '../../trips/data/wandy_ontrip_action_models.dart';
import '../../trips/providers/trip_provider.dart';
import '../data/chat_models.dart';
import '../providers/chat_provider.dart';
import 'widgets/wandy_ontrip_action_card.dart';

/// Parses lightweight Markdown (`**bold**`, `[label](url)`, `### headings`,
/// and leading `* `/` - ` bullets) into a styled [TextSpan] tree without
/// exposing raw `[label](https://...)` Markdown syntax.
TextSpan buildWandyFormattedTextSpan(
  String rawText,
  TextStyle baseStyle, {
  TapGestureRecognizer Function(String url)? recognizerFactory,
}) {
  if (rawText.isEmpty) {
    return TextSpan(text: '', style: baseStyle);
  }
  final sanitizedText = humanizeEmbeddedCategoryTokensVi(rawText);

  final inlineTokenRegex = RegExp(
    r'\[([^\[\]]+)\]\((https?://[^\s\)]+(?:\([^\s\)]*\)[^\s\)]*)*)\)|\*\*(.+?)\*\*|(?<!\*)\*(?!\s|\*)([^\*\n]+?)(?<!\s|\*)\*(?!\*)|(https?://[^\s\)\]\*,;]+)',
  );
  final headingRegex = RegExp(r'^\s*#{1,4}\s+(.+)$');
  final bulletRegex = RegExp(r'^(\s*)[\*\-]\s+(.*)$');

  List<InlineSpan> parseInlineTokens(String text, TextStyle lineStyle) {
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in inlineTokenRegex.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      final linkLabel = match.group(1);
      final linkUrl = match.group(2);
      final boldContent = match.group(3);
      final italicContent = match.group(4);
      final bareUrl = match.group(5);
      if (linkLabel != null && linkUrl != null) {
        final cleanLabel = linkLabel.replaceAll('**', '').trim();
        spans.add(
          TextSpan(
            text: cleanLabel.isNotEmpty ? cleanLabel : friendlySourceLabelFromUrl(linkUrl),
            style: lineStyle.copyWith(
              color: AppColors.primary,
              fontWeight: FontWeight.w700,
              decoration: TextDecoration.underline,
            ),
            recognizer: recognizerFactory?.call(linkUrl.trim()),
          ),
        );
      } else if (boldContent != null) {
        spans.add(
          TextSpan(
            text: boldContent,
            style: lineStyle.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      } else if (italicContent != null) {
        final italicStyle = lineStyle.copyWith(fontStyle: FontStyle.italic);
        spans.add(
          TextSpan(
            style: italicStyle,
            children: parseInlineTokens(italicContent, italicStyle),
          ),
        );
      } else if (bareUrl != null) {
        final cleanBare = bareUrl.trim().replaceFirst(RegExp(r'[.]+$'), '');
        spans.add(
          TextSpan(
            text: friendlySourceLabelFromUrl(cleanBare),
            style: lineStyle.copyWith(
              color: AppColors.primary,
              fontWeight: FontWeight.w700,
              decoration: TextDecoration.underline,
            ),
            recognizer: recognizerFactory?.call(cleanBare),
          ),
        );
      }
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    if (spans.isEmpty) {
      spans.add(TextSpan(text: text));
    }
    return spans;
  }

  final lines = sanitizedText.split('\n');
  final children = <InlineSpan>[];

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final headingMatch = headingRegex.firstMatch(line);
    if (headingMatch != null) {
      final headingText = headingMatch.group(1) ?? '';
      final headingStyle = baseStyle.copyWith(fontWeight: FontWeight.w700);
      children.add(
        TextSpan(
          style: headingStyle,
          children: parseInlineTokens(headingText, headingStyle),
        ),
      );
    } else {
      final bulletMatch = bulletRegex.firstMatch(line);
      final normalizedLine = bulletMatch != null
          ? '${bulletMatch.group(1) ?? ''}• ${bulletMatch.group(2) ?? ''}'
          : line;
      children.addAll(parseInlineTokens(normalizedLine, baseStyle));
    }
    if (i < lines.length - 1) {
      children.add(const TextSpan(text: '\n'));
    }
  }

  return TextSpan(style: baseStyle, children: children);
}

class _WandyFormattedMessageText extends StatefulWidget {
  final String messageId;
  final String content;
  final TextStyle style;
  final void Function(String url) onTapUrl;

  const _WandyFormattedMessageText({
    required this.messageId,
    required this.content,
    required this.style,
    required this.onTapUrl,
  });

  @override
  State<_WandyFormattedMessageText> createState() =>
      _WandyFormattedMessageTextState();
}

class _WandyFormattedMessageTextState
    extends State<_WandyFormattedMessageText> {
  final List<TapGestureRecognizer> _recognizers = [];

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void didUpdateWidget(covariant _WandyFormattedMessageText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content) {
      _disposeRecognizers();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final span = buildWandyFormattedTextSpan(
      widget.content,
      widget.style,
      recognizerFactory: (url) {
        final recognizer = TapGestureRecognizer()
          ..onTap = () => widget.onTapUrl(url);
        _recognizers.add(recognizer);
        return recognizer;
      },
    );
    return SelectionArea(
      child: Text.rich(
        span,
        key: Key('ai_chat_message_text_${widget.messageId}'),
      ),
    );
  }
}

/// Single-line label that prioritizes keeping the city/branch suffix
/// (e.g. ` · Đà Nẵng` in `"Bảo tàng Hồ Chí Minh · Đà Nẵng"`) visible on narrow
/// viewports (`360dp`) or when the soft keyboard is open.
class _BranchPreservingSingleLineText extends StatelessWidget {
  final String prefix;
  final String placeName;
  final String? city;
  final TextStyle style;
  final Key? textKey;

  const _BranchPreservingSingleLineText({
    this.prefix = '',
    required this.placeName,
    this.city,
    required this.style,
    this.textKey,
  });

  @override
  Widget build(BuildContext context) {
    final cleanPlace = placeName.trim();
    final cleanCity = city?.trim() ?? '';
    final formattedPlace = formatPlaceWithBranch(cleanPlace, cleanCity);
    final fullText = '$prefix$formattedPlace';
    final hasDistinctBranchSuffix = cleanCity.isNotEmpty &&
        formattedPlace.endsWith(' · $cleanCity');

    if (!hasDistinctBranchSuffix) {
      return Text(
        fullText,
        key: textKey,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    final branchSuffix = ' · $cleanCity';
    return Semantics(
      label: fullText,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxSuffixWidth = constraints.maxWidth.isFinite &&
                  constraints.maxWidth > 24
              ? constraints.maxWidth * 0.65
              : double.infinity;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  '$prefix$cleanPlace',
                  key: textKey,
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxSuffixWidth),
                child: Text(
                  branchSuffix,
                  style: style,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

final wandyPhotoImageProviderBuilder =
    Provider<ImageProvider Function(String url)>(
  (ref) => (url) => CachedNetworkImageProvider(
        url,
        headers: const {
          'User-Agent':
              'GoMateMobile/1.0 (https://github.com/namnh102/wanderai) Flutter',
        },
      ),
);

class AiChatScreen extends ConsumerStatefulWidget {
  final String? initialTripId;
  final String? initialItemId;

  const AiChatScreen({
    super.key,
    this.initialTripId,
    this.initialItemId,
  });

  @override
  ConsumerState<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends ConsumerState<AiChatScreen> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();
  final Map<String, GlobalKey> _assistantBubbleKeys = <String, GlobalKey>{};
  final Set<String> _expandedLongPlanMessages = <String>{};
  bool _showErrorSupportDetail = false;

  static String _buildCompactPlanLeadContent(String fullText) {
    final lines = fullText
        .split('\n')
        .map((l) => l.trimRight())
        .where((l) => l.trim().isNotEmpty)
        .toList();
    if (lines.length <= 2) return fullText;
    final buf = StringBuffer();
    var count = 0;
    for (final line in lines) {
      final cleanedLine = line
          .replaceAll(
            RegExp(
              r'\s*\*\([^)]*\)\*\.?|\s*\((?:theo|nguồn|Vé\s+tiêu\s+chuẩn|biểu\s+giá)[^)]*\)\.?'),
            '',
          )
          .trimRight();
      if (cleanedLine.isEmpty) continue;
      if (count >= 2 && (buf.length + cleanedLine.length) > 190) {
        break;
      }
      if (buf.isNotEmpty) buf.writeln();
      buf.write(cleanedLine);
      count++;
      if (count >= 2 && buf.length >= 110) {
        break;
      }
    }
    return buf.toString();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _bindInitialOnTripContextIfProvided();
      _applyPendingPrompt();
    });
    final initialDraft = ref.read(chatProvider).currentDraft;
    if (initialDraft.isNotEmpty) {
      _syncControllerText(initialDraft);
    }
  }

  Future<void> _bindInitialOnTripContextIfProvided() async {
    if (!mounted) return;
    final pendingHandoff = ref.read(pendingOnTripWandyHandoffProvider);
    final routeTripId = widget.initialTripId?.trim() ?? '';
    final routeItemId = widget.initialItemId?.trim() ?? '';

    WandyOnTripHandoffContext? effective;
    if (routeTripId.isNotEmpty && routeItemId.isNotEmpty) {
      if (pendingHandoff != null &&
          pendingHandoff.tripId == routeTripId &&
          pendingHandoff.itemId == routeItemId) {
        effective = pendingHandoff;
      } else {
        effective = WandyOnTripHandoffContext(
          tripId: routeTripId,
          itemId: routeItemId,
        );
      }
    } else if (pendingHandoff != null) {
      effective = pendingHandoff;
    }

    if (effective == null) return;
    ref.read(pendingOnTripWandyHandoffProvider.notifier).state = null;
    ref.read(chatProvider.notifier).bindOnTripContext(effective);

    // Hydrate stop name & trip title if opened strictly from deep-link query params
    if (effective.stopName == null || effective.tripTitle == null) {
      final trip = await ref
          .read(chatProvider.notifier)
          .resolveTripForOnTripContext(effective.tripId);
      if (!mounted || trip == null) return;
      for (final d in trip.itineraries) {
        for (final it in d.items) {
          if (it.id == effective.itemId) {
            ref.read(chatProvider.notifier).bindOnTripContext(
                  WandyOnTripHandoffContext(
                    tripId: trip.id,
                    itemId: it.id,
                    tripTitle: trip.title,
                    stopName: resolveStopDisplayName(it),
                    placeId: it.placeId,
                  ),
                );
            return;
          }
        }
      }
    }
  }

  void _syncControllerText(String nextText) {
    if (_textController.text == nextText) return;
    _textController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
  }

  void _applyPendingPrompt() {
    if (!mounted) return;
    final modalRoute = ModalRoute.of(context);
    if (modalRoute != null && !modalRoute.isCurrent) {
      return;
    }
    final pending = ref.read(pendingChatPromptProvider);
    if (pending != null && pending.trim().isNotEmpty) {
      ref.read(pendingChatPromptProvider.notifier).state = null;
      final chatState = ref.read(chatProvider);
      if (chatState.visibleMessages.isEmpty &&
          (chatState.currentDraft.trim().isEmpty ||
              chatState.isCurrentDraftAutoPrefilled)) {
        ref
            .read(chatProvider.notifier)
            .updateDraftForActiveScope(pending, isAutoPrefilled: true);
        _syncControllerText(pending);
      } else {
        _syncControllerText(chatState.currentDraft);
      }
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  final Set<String> _expandedSourceMessageIds = <String>{};
  bool _showSuggestionsWhenHasMessages = false;

  GlobalKey _keyForAssistantBubble(String messageId) {
    return _assistantBubbleKeys.putIfAbsent(messageId, GlobalKey.new);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _scrollToAssistantAnswerTop(ChatMessage assistantMessage) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final bubbleCtx =
          _assistantBubbleKeys[assistantMessage.id]?.currentContext;
      if (bubbleCtx != null) {
        final scrollable = Scrollable.maybeOf(bubbleCtx);
        final bubbleBox = bubbleCtx.findRenderObject() as RenderBox?;
        final viewportBox =
            scrollable?.context.findRenderObject() as RenderBox?;
        if (bubbleBox != null &&
            viewportBox != null &&
            bubbleBox.hasSize &&
            viewportBox.hasSize) {
          // If the entire assistant bubble fits inside the viewport, scroll to bottom
          // so both the first line and the bottom actions are visible together.
          if (bubbleBox.size.height <= viewportBox.size.height - 16) {
            _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
            return;
          }
          final dyInViewport =
              bubbleBox.localToGlobal(Offset.zero, ancestor: viewportBox).dy;
          const desiredTop = 8.0;
          final target = (_scrollController.position.pixels +
                  dyInViewport -
                  desiredTop)
              .clamp(0.0, _scrollController.position.maxScrollExtent);
          _scrollController.jumpTo(target);
          return;
        }
      }
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  Future<void> _handleSend() async {
    if (ref.read(chatProvider).isLoading) return;
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    final isKbOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (_showSuggestionsWhenHasMessages) {
      setState(() => _showSuggestionsWhenHasMessages = false);
    }

    _textController.clear();
    _scrollToBottom();
    await ref
        .read(chatProvider.notifier)
        .sendMessage(text, isKeyboardOpen: isKbOpen);
  }

  @override
  Widget build(BuildContext context) {
    final chatState = ref.watch(chatProvider);
    final cs = Theme.of(context).colorScheme;

    // Sync per-scope drafts and keep answer start visible when assistant replies arrive
    ref.listen<ChatState>(chatProvider, (prev, next) {
      if (prev?.activeScopeKey != next.activeScopeKey) {
        _syncControllerText(next.currentDraft);
      } else if (next.currentDraft.isEmpty &&
          prev != null &&
          prev.currentDraft.isNotEmpty &&
          _textController.text == prev.currentDraft) {
        _textController.clear();
      }
      final prevLen = prev?.visibleMessages.length ?? 0;
      final nextVisible = next.visibleMessages;
      if (prevLen != nextVisible.length && nextVisible.isNotEmpty) {
        final newest = nextVisible.last;
        if (newest.isAssistant) {
          _scrollToAssistantAnswerTop(newest);
        } else {
          _scrollToBottom();
        }
      }
    });

    // Consume quick-action prompt handoff from Home / Discover when foregrounded
    ref.listen<String?>(pendingChatPromptProvider, (prev, next) {
      if (next != null && next.trim().isNotEmpty) {
        _applyPendingPrompt();
      }
    });

    final router = GoRouter.maybeOf(context);
    final canPopRoute =
        router?.canPop() ?? Navigator.maybeOf(context)?.canPop() ?? false;
    String? currentPath;
    try {
      currentPath = router?.routerDelegate.currentConfiguration.uri.path;
    } catch (_) {
      currentPath = null;
    }
    final returnLocation = ref.watch(wandyReturnLocationProvider);
    final canReturnToOriginTab = !canPopRoute &&
        router != null &&
        (returnLocation != null || currentPath == '/ai');
    final showBackButton = canPopRoute || canReturnToOriginTab;
    final isKeyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final hasActivePlace = chatState.activePlaceName != null &&
        chatState.activePlaceName!.trim().isNotEmpty;
    final hasActiveArea = !hasActivePlace &&
        chatState.activeAreaName != null &&
        chatState.activeAreaName!.trim().isNotEmpty;

    void handleBackNavigation() {
      FocusScope.of(context).unfocus();
      if (router != null && router.canPop()) {
        router.pop();
        return;
      }
      final nav = Navigator.maybeOf(context);
      if (nav != null && nav.canPop()) {
        nav.maybePop();
        return;
      }
      if (router != null) {
        final target = (returnLocation != null &&
                returnLocation.isNotEmpty &&
                returnLocation != '/ai')
            ? returnLocation
            : '/';
        ref.read(wandyReturnLocationProvider.notifier).state = null;
        context.go(target);
      }
    }

    return PopScope(
      canPop: !canReturnToOriginTab,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && canReturnToOriginTab) {
          handleBackNavigation();
        }
      },
      child: Scaffold(
        key: const Key('ai_chat_scaffold'),
        appBar: AppBar(
          toolbarHeight: isKeyboardOpen ? 46 : kToolbarHeight,
          automaticallyImplyLeading: false,
          leading: showBackButton
              ? Semantics(
                  button: true,
                  label: 'Quay lại',
                  child: IconButton(
                    key: const Key('ai_chat_back'),
                    icon: const Icon(Icons.arrow_back),
                    tooltip: 'Quay lại',
                    onPressed: handleBackNavigation,
                  ),
                )
              : null,
          title: Row(
            children: [
              Container(
                padding: EdgeInsets.all(isKeyboardOpen ? 5 : 6),
                decoration: const BoxDecoration(
                  color: AppColors.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.auto_awesome,
                  color: AppColors.primary,
                  size: isKeyboardOpen ? 17 : 20,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isKeyboardOpen && (hasActivePlace || hasActiveArea))
                      _BranchPreservingSingleLineText(
                        textKey: const Key('ai_chat_header_context_label'),
                        prefix: 'Wandy · ',
                        placeName: hasActivePlace
                            ? (chatState.activePlaceSameCityDisambiguated &&
                                    chatState.activePlaceAddress != null &&
                                    chatState.activePlaceAddress!
                                        .trim()
                                        .isNotEmpty
                                ? '${chatState.activePlaceName!} (${chatState.activePlaceAddress!.split(',').first.trim()})'
                                : chatState.activePlaceName!)
                            : 'Khu vực ${chatState.activeAreaName!}',
                        city: hasActivePlace ? chatState.activePlaceCity : null,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                          color: AppColors.textPrimary,
                        ),
                      )
                    else ...[
                      const Text(
                        'Wandy',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      if (!isKeyboardOpen)
                        if (hasActivePlace || hasActiveArea)
                          _BranchPreservingSingleLineText(
                            textKey: const Key('ai_chat_header_context_label'),
                            placeName: hasActivePlace
                                ? (chatState.activePlaceSameCityDisambiguated &&
                                        chatState.activePlaceAddress != null &&
                                        chatState.activePlaceAddress!
                                            .trim()
                                            .isNotEmpty
                                    ? '${chatState.activePlaceName!} (${chatState.activePlaceAddress!.split(',').first.trim()})'
                                    : chatState.activePlaceName!)
                                : 'Khu vực: ${chatState.activeAreaName!}',
                            city: hasActivePlace
                                ? chatState.activePlaceCity
                                : null,
                            style: AppTypography.bodyS.copyWith(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primary,
                            ),
                          )
                        else
                          Text(
                            'AI Travel Copilot',
                            style: AppTypography.bodyS.copyWith(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                            ),
                          ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          actions: [
            if (chatState.visibleMessages.isNotEmpty)
              IconButton(
                key: const Key('ai_chat_clear_conversation_button'),
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Xóa cuộc trò chuyện',
                color: AppColors.textSecondary,
                onPressed: () {
                  _textController.clear();
                  ref
                      .read(chatProvider.notifier)
                      .clearConversation(preserveActivePlace: true);
                },
              ),
          ],
        ),
        body: SafeArea(
          child: ResponsiveWrapper(
            maxWidth: 720.0,
            child: Column(
              children: [
                if (chatState.activeOnTripContext != null)
                  Container(
                    key: const Key('wandy_ontrip_context_banner'),
                    width: double.infinity,
                    padding: EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: isKeyboardOpen ? 4 : AppSpacing.xs + 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primaryContainer.withValues(alpha: 0.55),
                      border: const Border(
                        bottom: BorderSide(color: AppColors.border),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.navigation_outlined,
                              size: 15,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Đang đi · ${chatState.activeOnTripContext!.stopName ?? chatState.activeOnTripContext!.itemId}'
                                '${chatState.activeOnTripContext!.tripTitle != null ? ' (${chatState.activeOnTripContext!.tripTitle})' : ''}',
                                key: const Key('wandy_ontrip_context_label'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.bodyS.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (!isKeyboardOpen) ...[
                          const SizedBox(height: 6),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                ActionChip(
                                  key: const Key('wandy_ontrip_quick_reminder_chip'),
                                  visualDensity: VisualDensity.compact,
                                  avatar: const Icon(
                                    Icons.notifications_active_outlined,
                                    size: 14,
                                    color: AppColors.primary,
                                  ),
                                  label: const Text(
                                    'Nhắc trước 15 phút',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  onPressed: chatState.isLoading
                                      ? null
                                      : () => ref
                                          .read(chatProvider.notifier)
                                          .sendMessage(
                                            'Nhắc mình trước 15 phút cho chặng này',
                                          ),
                                ),
                                const SizedBox(width: 6),
                                ActionChip(
                                  key: const Key('wandy_ontrip_quick_note_chip'),
                                  visualDensity: VisualDensity.compact,
                                  avatar: const Icon(
                                    Icons.edit_note_rounded,
                                    size: 15,
                                    color: AppColors.primary,
                                  ),
                                  label: const Text(
                                    'Thêm ghi chú',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  onPressed: chatState.isLoading
                                      ? null
                                      : () => ref
                                          .read(chatProvider.notifier)
                                          .sendMessage(
                                            'Ghi chú cho chặng này: Mang thẻ sinh viên bản cứng',
                                          ),
                                ),
                                const SizedBox(width: 6),
                                ActionChip(
                                  key: const Key('wandy_ontrip_quick_directions_chip'),
                                  visualDensity: VisualDensity.compact,
                                  avatar: const Icon(
                                    Icons.directions_outlined,
                                    size: 14,
                                    color: AppColors.primary,
                                  ),
                                  label: const Text(
                                    'Chỉ đường chặng này',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  onPressed: chatState.isLoading
                                      ? null
                                      : () => ref
                                          .read(chatProvider.notifier)
                                          .sendMessage(
                                            'Chỉ đường tới chặng này',
                                          ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  )
                else if (hasActivePlace || hasActiveArea)
                  Container(
                    key: const Key('ai_chat_active_place_banner'),
                    width: double.infinity,
                    padding: EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: isKeyboardOpen ? 4 : AppSpacing.xs,
                    ),
                    decoration: BoxDecoration(
                      color:
                          AppColors.primaryContainer.withValues(alpha: 0.45),
                      border: const Border(
                        bottom: BorderSide(color: AppColors.border),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Builder(
                          builder: (bannerCtx) {
                            final compactBannerLayout =
                                MediaQuery.sizeOf(bannerCtx).width < 390 &&
                                    MediaQuery.textScalerOf(bannerCtx)
                                            .scale(1) >=
                                        1.2;
                            final labelWidget = _BranchPreservingSingleLineText(
                              textKey: const Key('ai_chat_active_place_label'),
                              prefix: hasActiveArea
                                  ? 'Đang hỏi theo khu vực: '
                                  : 'Đang hỏi về: ',
                              placeName: hasActiveArea
                                  ? chatState.activeAreaName!
                                  : (chatState
                                              .activePlaceSameCityDisambiguated &&
                                          chatState.activePlaceAddress !=
                                              null &&
                                          chatState.activePlaceAddress!
                                              .trim()
                                              .isNotEmpty
                                      ? '${chatState.activePlaceName!} (${chatState.activePlaceAddress!.split(',').first.trim()})'
                                      : chatState.activePlaceName!),
                              city: hasActivePlace
                                  ? chatState.activePlaceCity
                                  : null,
                              style: AppTypography.bodyS.copyWith(
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                                height: 1.3,
                              ),
                            );
                            final directionsBtn = (!isKeyboardOpen &&
                                    hasActivePlace &&
                                    chatState.activePlaceId != null &&
                                    chatState.activePlaceId!.trim().isNotEmpty)
                                ? Semantics(
                                    button: true,
                                    excludeSemantics: true,
                                    label: (chatState.activePlaceDisplayLabel ??
                                                chatState.activePlaceName ??
                                                '')
                                            .trim()
                                            .isNotEmpty
                                        ? 'Chỉ đường đến địa điểm đang hỏi: ${(chatState.activePlaceDisplayLabel ?? chatState.activePlaceName ?? '').trim()}'
                                        : 'Chỉ đường',
                                    child: TextButton.icon(
                                      key: const Key(
                                        'ai_chat_active_place_directions',
                                      ),
                                      onPressed: () => _openPlaceDirections(
                                        placeId: chatState.activePlaceId!,
                                        placeName:
                                            chatState.activePlaceDisplayLabel ??
                                                chatState.activePlaceName ??
                                                '',
                                      ),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      icon: const Icon(
                                        Icons.directions_outlined,
                                        size: 14,
                                        color: AppColors.primary,
                                      ),
                                      label: const Text(
                                        'Chỉ đường',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    ),
                                  )
                                : null;
                            final clearBtn = Tooltip(
                              message: 'Bỏ ngữ cảnh địa điểm đang hỏi',
                              child: OutlinedButton.icon(
                                key: const Key('ai_chat_clear_active_place'),
                                onPressed: () {
                                  ref
                                      .read(chatProvider.notifier)
                                      .selectPlaceForChat(null);
                                },
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  minimumSize: const Size(0, 26),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  backgroundColor: AppColors.surface,
                                  side: BorderSide(
                                    color: AppColors.primary
                                        .withValues(alpha: 0.35),
                                  ),
                                  shape: const RoundedRectangleBorder(
                                    borderRadius: AppRadius.pillRadius,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.location_off_outlined,
                                  size: 13,
                                  color: AppColors.textSecondary,
                                ),
                                label: const Text(
                                  'Bỏ chọn',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            );
                            if (compactBannerLayout) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        hasActiveArea
                                            ? Icons.travel_explore_rounded
                                            : Icons.place_outlined,
                                        size: 16,
                                        color: AppColors.primary,
                                      ),
                                      const SizedBox(width: AppSpacing.xs),
                                      Expanded(child: labelWidget),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (directionsBtn != null) directionsBtn,
                                      clearBtn,
                                    ],
                                  ),
                                ],
                              );
                            }
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Icon(
                                  hasActiveArea
                                      ? Icons.travel_explore_rounded
                                      : Icons.place_outlined,
                                  size: 16,
                                  color: AppColors.primary,
                                ),
                                const SizedBox(width: AppSpacing.xs),
                                Expanded(child: labelWidget),
                                const SizedBox(width: 6),
                                if (directionsBtn != null) ...[
                                  directionsBtn,
                                  const SizedBox(width: 4),
                                ],
                                clearBtn,
                              ],
                            );
                          },
                        ),
                        // Collapse the 4 suggestion chips once the conversation has messages
                        // so answers stay high in the viewport instead of being pushed down.
                        if (!isKeyboardOpen &&
                            hasActivePlace &&
                            chatState.visibleMessages.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: InkWell(
                              key: const Key(
                                'ai_chat_toggle_suggestions_button',
                              ),
                              borderRadius: AppRadius.pillRadius,
                              onTap: () {
                                setState(() {
                                  _showSuggestionsWhenHasMessages =
                                      !_showSuggestionsWhenHasMessages;
                                });
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                  vertical: 2,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _showSuggestionsWhenHasMessages
                                          ? Icons.expand_less_rounded
                                          : Icons.expand_more_rounded,
                                      size: 14,
                                      color: AppColors.primary,
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      _showSuggestionsWhenHasMessages
                                          ? 'Thu gọn gợi ý'
                                          : 'Gợi ý câu hỏi (4)',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (!isKeyboardOpen &&
                            hasActivePlace &&
                            (chatState.visibleMessages.isEmpty ||
                                _showSuggestionsWhenHasMessages)) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            key: const Key('ai_chat_place_suggestions_strip'),
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              _buildSuggestionChip(
                                'Khách từng đi đánh giá nơi này thế nào?',
                                compact: true,
                              ),
                              _buildSuggestionChip(
                                'Giá vé và giờ mở cửa theo nguồn nào?',
                                compact: true,
                              ),
                              _buildSuggestionChip(
                                'Cho tôi xem ảnh ở đây',
                                compact: true,
                              ),
                              _buildSuggestionChip(
                                'Có video trải nghiệm ở đây không?',
                                compact: true,
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                // Message List or Empty State
                Expanded(
                  key: const Key('ai_chat_conversation_viewport'),
                  child: chatState.visibleMessages.isEmpty
                      ? _buildEmptyState(isKeyboardOpen: isKeyboardOpen)
                      : _buildMessageList(chatState, cs),
                ),

                // Error & Retry Banner
                if (chatState.hasError && chatState.errorMessage != null)
                  _buildErrorBanner(chatState, cs),

                // Input Bar
                _buildInputBar(chatState, cs, isKeyboardOpen: isKeyboardOpen),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState({bool isKeyboardOpen = false}) {
    if (isKeyboardOpen) {
      return Align(
        alignment: Alignment.topCenter,
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.auto_awesome,
                    size: 18,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Nhập câu hỏi của bạn cho Wandy bên dưới',
                      style: AppTypography.bodyM.copyWith(
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildSuggestionChip('Giá vé và giờ mở cửa theo nguồn nào?'),
                    const SizedBox(width: 6),
                    _buildSuggestionChip('Cho tôi xem ảnh ở đây'),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: const BoxDecoration(
                color: AppColors.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.auto_awesome, size: 34, color: AppColors.primary),
            ),
            const SizedBox(height: AppSpacing.md),
            const Text(
              'Xin chào, mình là Wandy!',
              style: AppTypography.h2,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Trợ lý AI chuyên về du lịch Việt Nam. Mình có thể gợi ý điểm đến, lập lịch trình, và giải đáp thông tin được xác thực.',
              style: AppTypography.bodyM.copyWith(height: 1.45),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.lg),
            const Text(
              'Gợi ý câu hỏi:',
              style: AppTypography.label,
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.sm,
              alignment: WrapAlignment.center,
              children: [
                _buildSuggestionChip('Gợi ý 3 điểm du lịch Đà Nẵng'),
                _buildSuggestionChip('Thời tiết Hà Giang hôm nay thế nào?'),
                _buildSuggestionChip('Ngân sách du lịch Phú Quốc 3 ngày'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSuggestionChip(String text, {bool compact = false}) {
    return ActionChip(
      visualDensity: compact ? VisualDensity.compact : null,
      materialTapTargetSize:
          compact ? MaterialTapTargetSize.shrinkWrap : null,
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 6, vertical: 0)
          : null,
      label: Text(
        text,
        style: AppTypography.bodyS.copyWith(
          fontSize: compact ? 11.5 : 12.5,
          color: AppColors.primary,
        ),
      ),
      backgroundColor: AppColors.primaryContainer.withValues(alpha: 0.5),
      side: BorderSide(color: AppColors.primary.withValues(alpha: 0.3)),
      shape: const RoundedRectangleBorder(borderRadius: AppRadius.pillRadius),
      onPressed: () {
        if (ref.read(chatProvider).isLoading) return;
        _textController.text = text;
        _handleSend();
      },
    );
  }

  Widget _buildMessageList(ChatState chatState, ColorScheme cs) {
    final visible = chatState.visibleMessages;
    final itemCount = visible.length + (chatState.isLoading ? 1 : 0);

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.mdSmall,
        AppSpacing.md,
        AppSpacing.lg + 10,
      ),
      itemCount: itemCount,
      itemBuilder: (context, index) {
        if (index == visible.length && chatState.isLoading) {
          return _buildLoadingBubble(cs);
        }

        final message = visible[index];
        return _buildMessageBubble(message, chatState, cs);
      },
    );
  }

  Widget _buildMessageBubble(
    ChatMessage message,
    ChatState chatState,
    ColorScheme cs,
  ) {
    final isUser = message.isUser;
    final multiPoiCard = isUser
        ? null
        : parseWandyMultiPoiReply(
            message.content,
            partyDescriptionHint: message.planningContext?.partyDescription,
          );
    final isMultiPoiPlanCard =
        !isUser && !message.isError && message.canPlanTrip && multiPoiCard != null;
    final displayContent = isUser
        ? message.content
        : reorderWandyReplyAnswerFirst(
            message.content,
            userPrompt: message.sourceUserPrompt,
          );
    final msgPlaceName = message.photoPlaceName ?? message.contextPlaceName;
    final msgPlaceCity = message.photoPlaceCity ?? message.contextPlaceCity;

    return Padding(
      key: isUser ? null : _keyForAssistantBubble(message.id),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isUser) ...[
            const CircleAvatar(
              radius: 16,
              backgroundColor: AppColors.primaryContainer,
              child: Icon(Icons.auto_awesome, size: 16, color: AppColors.primary),
            ),
            const SizedBox(width: AppSpacing.sm),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.mdSmall,
              ),
              decoration: BoxDecoration(
                color: isUser ? AppColors.primary : AppColors.surface,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(AppRadius.card),
                  topRight: const Radius.circular(AppRadius.card),
                  bottomLeft: Radius.circular(isUser ? AppRadius.card : 4),
                  bottomRight: Radius.circular(isUser ? 4 : AppRadius.card),
                ),
                border: isUser
                    ? null
                    : Border.all(color: AppColors.border, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isUser)
                    SelectableText(
                      displayContent,
                      style: AppTypography.bodyM.copyWith(
                        fontSize: 14.5,
                        height: 1.48,
                        color: AppColors.onPrimary,
                      ),
                    )
                  else if (isMultiPoiPlanCard) ...[
                    // Mục 10–14: Lịch hai chặng -> Phần tiền đã biết -> Nút Lập lịch lên trước;
                    // Giờ mở cửa chi tiết (theo tiêu đề từng nơi) và nguồn nằm ở phần mở rộng bên dưới.
                    _WandyFormattedMessageText(
                      messageId: message.id,
                      content: multiPoiCard.leadMarkdown,
                      style: AppTypography.bodyM.copyWith(
                        fontSize: 14.5,
                        height: 1.48,
                        color: AppColors.textPrimary,
                      ),
                      onTapUrl: _launchSourceUrl,
                    ),
                    _buildPlanForTripAction(message, chatState, cs),
                    Builder(
                      builder: (_) {
                        final isExpanded =
                            _expandedLongPlanMessages.contains(message.id);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Semantics(
                                button: true,
                                label: isExpanded
                                    ? 'Thu gọn giờ mở cửa và nguồn kiểm chứng'
                                    : 'Xem giờ mở cửa, địa chỉ và nguồn kiểm chứng',
                                child: InkWell(
                                  key: Key(
                                    'wandy_toggle_long_plan_reply_${message.id}',
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () {
                                    setState(() {
                                      if (isExpanded) {
                                        _expandedLongPlanMessages
                                            .remove(message.id);
                                      } else {
                                        _expandedLongPlanMessages
                                            .add(message.id);
                                      }
                                    });
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 6,
                                      horizontal: 2,
                                    ),
                                    child: Text(
                                      isExpanded
                                          ? 'Thu gọn giờ mở cửa & nguồn ▴'
                                          : 'Xem giờ mở cửa, địa chỉ & nguồn ▾',
                                      style: AppTypography.bodyS.copyWith(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.primary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (isExpanded) ...[
                              const SizedBox(height: 6),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppColors.primaryContainer.withValues(
                                    alpha: 0.18,
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AppColors.border),
                                ),
                                child: _WandyFormattedMessageText(
                                  messageId: '${message.id}_expanded_details',
                                  content: multiPoiCard.expandedDetailsMarkdown,
                                  style: AppTypography.bodyS.copyWith(
                                    fontSize: 13.5,
                                    height: 1.48,
                                    color: AppColors.textPrimary,
                                  ),
                                  onTapUrl: _launchSourceUrl,
                                ),
                              ),
                              _buildMultiPoiStopDirectionsButtons(message),
                              if (message.retrievalStatus ==
                                      RetrievalStatus.ok &&
                                  message.sources.isNotEmpty)
                                _buildSourcesSection(
                                  message.id,
                                  message.sources,
                                  cs,
                                  placeName: msgPlaceName,
                                  placeCity: msgPlaceCity,
                                  sourceCityByUrl: message.sourceCityByUrl,
                                ),
                            ],
                          ],
                        );
                      },
                    ),
                  ] else ...[
                    Builder(
                      builder: (_) {
                        final isCollapsiblePlan = !message.isError &&
                            message.canPlanTrip &&
                            displayContent.length > 340;
                        final isExpanded =
                            _expandedLongPlanMessages.contains(message.id);
                        final effectiveText =
                            (isCollapsiblePlan && !isExpanded)
                                ? _buildCompactPlanLeadContent(displayContent)
                                : displayContent;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _WandyFormattedMessageText(
                              messageId: message.id,
                              content: effectiveText,
                              style: AppTypography.bodyM.copyWith(
                                fontSize: 14.5,
                                height: 1.5,
                                color: AppColors.textPrimary,
                              ),
                              onTapUrl: _launchSourceUrl,
                            ),
                            if (isCollapsiblePlan)
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Semantics(
                                  button: true,
                                  child: InkWell(
                                    key: Key(
                                      'wandy_toggle_long_plan_reply_${message.id}',
                                    ),
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () {
                                      setState(() {
                                        if (isExpanded) {
                                          _expandedLongPlanMessages
                                              .remove(message.id);
                                        } else {
                                          _expandedLongPlanMessages
                                              .add(message.id);
                                        }
                                      });
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      child: Text(
                                        isExpanded
                                            ? 'Thu gọn chi tiết ▴'
                                            : 'Xem đầy đủ giờ, giá & địa chỉ ▾',
                                        style: AppTypography.bodyS.copyWith(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                  if (!isUser &&
                      !message.isError &&
                      message.onTripProposal != null)
                    WandyOnTripActionCard(
                      messageId: message.id,
                      proposal: message.onTripProposal!,
                    ),
                  if (!isUser &&
                      !message.isError &&
                      message.canPlanTrip &&
                      !isMultiPoiPlanCard)
                    _buildPlanForTripAction(message, chatState, cs),
                  if (!isUser &&
                      !message.isError &&
                      message.placeCandidates.isNotEmpty &&
                      message.photoStatus != 'needs_place_selection')
                    _buildBranchDisambiguationSection(message, chatState, cs),
                  if (!isUser &&
                      !message.isError &&
                      (message.photos.isNotEmpty ||
                          message.isLoadingPhotos ||
                          message.photoStatus != null))
                    _buildPoiPhotosSection(message, chatState, cs),
                  if (!isUser && !message.isError && message.videos.isNotEmpty)
                    _buildVideosSection(message, cs),
                  if (!isUser &&
                      !message.isError &&
                      !isMultiPoiPlanCard &&
                      message.retrievalStatus == RetrievalStatus.ok &&
                      message.sources.isNotEmpty)
                    _buildSourcesSection(
                      message.id,
                      message.sources,
                      cs,
                      placeName: msgPlaceName,
                      placeCity: msgPlaceCity,
                      sourceCityByUrl: message.sourceCityByUrl,
                    ),
                  if (!isUser &&
                      !message.isError &&
                      message.retrievalStatus == RetrievalStatus.empty &&
                      message.answerMode != 'place_disambiguation' &&
                      message.placeCandidates.isEmpty)
                    _buildUngroundedNotice(),
                  if (!isUser &&
                      !message.isError &&
                      !isMultiPoiPlanCard &&
                      message.onTripProposal == null &&
                      message.photos.isEmpty &&
                      message.answerMode != 'place_disambiguation' &&
                      message.placeCandidates.isEmpty)
                    _buildMessagePoiDirectionsRow(message, chatState),
                ],
              ),
            ),
          ),
          if (isUser) const SizedBox(width: AppSpacing.sm),
        ],
      ),
    );
  }

  Widget _buildPlanForTripAction(
    ChatMessage message,
    ChatState chatState,
    ColorScheme cs,
  ) {
    final boundTripId = chatState.selectedTripId;
    final boundTripTitle = chatState.selectedTripTitle;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 12, thickness: 0.8, color: AppColors.border),
          if (boundTripId != null && boundTripTitle != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.luggage_outlined,
                    size: 13,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      'Chuyến đang gắn: $boundTripTitle',
                      style: AppTypography.bodyS.copyWith(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  InkWell(
                    key: Key('wandy_change_trip_${message.id}'),
                    onTap: () => _openTripPickerAndTransfer(message),
                    child: const Text(
                      'Đổi chuyến',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Semantics(
            button: true,
            label: 'Lập lịch cho chuyến đi',
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                key: Key('wandy_plan_for_trip_button_${message.id}'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primaryContainer.withValues(alpha: 0.75),
                  foregroundColor: AppColors.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: AppColors.primary.withValues(alpha: 0.35)),
                  ),
                ),
                onPressed: () => _handlePlanForTripTap(message, chatState),
                icon: const Icon(Icons.event_available_rounded, size: 17),
                label: const Text(
                  'Lập lịch cho chuyến đi',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
            ),
          ),
          if (hasReliableSuggestedScheduleInChat(message))
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                'Giờ trong Chat là gợi ý ban đầu · Xem trước để kiểm tra và chốt giờ lưu',
                key: Key('wandy_chat_initial_hours_hint_${message.id}'),
                style: AppTypography.bodyS.copyWith(
                  fontSize: 11,
                  height: 1.35,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _handlePlanForTripTap(
    ChatMessage message,
    ChatState chatState,
  ) async {
    final existingTripId = chatState.selectedTripId;
    if (existingTripId != null && existingTripId.isNotEmpty) {
      _dispatchWandyPlanHandoff(existingTripId, message);
      return;
    }
    await _openTripPickerAndTransfer(message);
  }

  Future<void> _openTripPickerAndTransfer(ChatMessage message) async {
    await ref.read(tripListProvider.notifier).loadTrips();
    if (!mounted) return;

    final chosenTrip = await showModalBottomSheet<TripModel>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return Consumer(
          builder: (ctx, sheetRef, _) {
            final tripState = sheetRef.watch(tripListProvider);
            final viewerId = sheetRef.watch(currentTripViewerIdProvider);
            final selectableTrips = (viewerId == null || viewerId.isEmpty)
                ? tripState.trips
                : tripState.trips
                    .where((t) => t.userId == viewerId)
                    .toList();
            return ConstrainedBox(
              key: const Key('wandy_trip_picker_sheet'),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.65,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Chọn chuyến đi để lập lịch',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(sheetCtx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Yêu cầu từ khung chat (số người, thời gian, ngân sách, sở thích) sẽ được chuyển nguyên sang bản xem trước lịch trình.',
                      style: AppTypography.bodyS.copyWith(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const Divider(height: 20),
                    if (tripState.isLoading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (selectableTrips.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Bạn chưa có chuyến đi nào do bạn làm chủ chuyến. Hãy tạo chuyến đi mới để lập lịch trình.',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: () {
                                Navigator.pop(sheetCtx);
                                context.push('/trips/create');
                              },
                              icon: const Icon(Icons.add),
                              label: const Text('Tạo chuyến đi mới'),
                            ),
                          ],
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: selectableTrips.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, idx) {
                            final t = selectableTrips[idx];
                            final destLabel = t.destinationName ?? '';
                            final budgetLabel = t.totalBudget != null
                                ? formatVndCurrencyAmount(
                                    t.totalBudget!,
                                    t.currency,
                                  )
                                : 'Chưa đặt ngân sách';
                            return ListTile(
                              key: Key('wandy_trip_option_${t.id}'),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              leading: const CircleAvatar(
                                backgroundColor: AppColors.primaryContainer,
                                child: Icon(
                                  Icons.luggage_outlined,
                                  color: AppColors.primary,
                                  size: 18,
                                ),
                              ),
                              title: Text(
                                t.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                destLabel.isNotEmpty
                                    ? '$destLabel • $budgetLabel'
                                    : budgetLabel,
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.pop(sheetCtx, t),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (chosenTrip == null || !mounted) return;
    ref
        .read(chatProvider.notifier)
        .selectTripForChat(chosenTrip.id, tripTitle: chosenTrip.title);
    _dispatchWandyPlanHandoff(chosenTrip.id, message);
  }

  void _dispatchWandyPlanHandoff(String tripId, ChatMessage message) {
    final promptText = (message.sourceUserPrompt ?? '').trim().isNotEmpty
        ? message.sourceUserPrompt!.trim()
        : (message.planningContext?.rawPrompt.trim().isNotEmpty == true
            ? message.planningContext!.rawPrompt.trim()
            : message.content.trim());
    final baseCtx = message.planningContext ??
        WandyPlanningContext.extractFromPrompt(promptText) ??
        WandyPlanningContext(rawPrompt: promptText);
    final chatState = ref.read(chatProvider);
    final isMultiPoiReply = baseCtx.recommendedPlaceIds.length >= 2 ||
        parseWandyMultiPoiReply(message.content) != null;
    final candidatePid = isMultiPoiReply
        ? null
        : (baseCtx.placeId?.trim().isNotEmpty == true)
            ? baseCtx.placeId!.trim()
            : (message.contextPlaceId?.trim().isNotEmpty == true)
                ? message.contextPlaceId!.trim()
                : (message.photoPlaceId?.trim().isNotEmpty == true)
                    ? message.photoPlaceId!.trim()
                    : chatState.activePlaceId?.trim();
    final candidatePname = isMultiPoiReply
        ? null
        : (baseCtx.placeName?.trim().isNotEmpty == true)
            ? baseCtx.placeName!.trim()
            : (message.contextPlaceName?.trim().isNotEmpty == true)
                ? message.contextPlaceName!.trim()
                : (message.photoPlaceName?.trim().isNotEmpty == true)
                    ? message.photoPlaceName!.trim()
                    : chatState.activePlaceName?.trim();
    final ctx = baseCtx.copyWith(
      rawPrompt: baseCtx.rawPrompt.trim().isNotEmpty
          ? baseCtx.rawPrompt.trim()
          : promptText,
      clearPlace: isMultiPoiReply,
      placeId: (candidatePid != null && candidatePid.isNotEmpty)
          ? candidatePid
          : null,
      placeName: (candidatePname != null && candidatePname.isNotEmpty)
          ? candidatePname
          : null,
      sessionLabelVi: baseCtx.sessionLabelVi ??
          WandyPlanningContext.extractSessionLabelVi(promptText),
    );
    ref.read(pendingWandyPlanHandoffProvider.notifier).state =
        PendingWandyPlanHandoff(
      tripId: tripId,
      rawPrompt: promptText,
      initialChatReply: message.content,
      planningContext: ctx,
    );
    context.push('/trips/$tripId');
  }

  Widget _buildUngroundedNotice() {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.info_outline,
            size: 12,
            color: AppColors.textSecondary,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Chưa có nguồn đối chiếu trực tiếp trong kho dữ liệu.',
              style: AppTypography.bodyS.copyWith(
                fontSize: 11,
                fontStyle: FontStyle.italic,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openPlaceDetail(String placeId) {
    final normalized = placeId.trim();
    if (normalized.isEmpty || !mounted) return;
    context.push('/places/$normalized');
  }

  Future<void> _openPlaceDirections({
    required String placeId,
    required String placeName,
  }) async {
    final normalized = placeId.trim();
    if (normalized.isEmpty || !mounted) return;
    await openUnifiedDirectionsFlow(
      context,
      ref,
      destinationName: placeName,
      placeId: normalized,
    );
  }

  Widget _buildBranchDisambiguationSection(
    ChatMessage message,
    ChatState chatState,
    ColorScheme cs,
  ) {
    final cands = message.placeCandidates;
    if (cands.isEmpty) return const SizedBox.shrink();
    final isKbOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Padding(
      key: Key('wandy_disambiguation_section_${message.id}'),
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 12, thickness: 0.8, color: AppColors.border),
          Text(
            'Chọn đúng cơ sở:',
            style: AppTypography.label.copyWith(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(height: 6),
          for (var i = 0; i < cands.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            Material(
              color: AppColors.primaryContainer.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                key: Key('wandy_disambig_candidate_${message.id}_$i'),
                borderRadius: BorderRadius.circular(10),
                onTap: chatState.isLoading
                    ? null
                    : () => ref
                        .read(chatProvider.notifier)
                        .selectDisambiguatedCandidate(
                          cands[i],
                          sourceQuestion: message.sourceUserPrompt,
                          siblingCandidates: cands,
                          isKeyboardOpen: isKbOpen,
                        ),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.place_outlined,
                          size: 16,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              cands[i].displayTitle,
                              style: AppTypography.bodyS.copyWith(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              (cands[i].address != null &&
                                      cands[i].address!.trim().isNotEmpty)
                                  ? 'Địa chỉ: ${cands[i].address!.trim()}'
                                  : 'Địa chỉ: Chưa có số nhà cụ thể trong dữ liệu',
                              key: Key(
                                'wandy_disambig_candidate_addr_${message.id}_$i',
                              ),
                              style: AppTypography.caption.copyWith(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: AppColors.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMessagePoiDirectionsRow(
    ChatMessage message,
    ChatState chatState,
  ) {
    final msgPlaceId = (message.photoPlaceId?.trim().isNotEmpty == true)
        ? message.photoPlaceId!.trim()
        : (message.videoTrace?.placeId?.trim().isNotEmpty == true)
            ? message.videoTrace!.placeId!.trim()
            : (message.planningContext?.placeId?.trim().isNotEmpty == true)
                ? message.planningContext!.placeId!.trim()
                : (chatState.activePlaceId?.trim().isNotEmpty == true)
                    ? chatState.activePlaceId!.trim()
                    : null;
    if (msgPlaceId == null || message.photoStatus == 'needs_place_selection') {
      return const SizedBox.shrink();
    }
    final msgPlaceCity = (message.photoPlaceCity?.trim().isNotEmpty == true)
        ? message.photoPlaceCity!.trim()
        : (chatState.activePlaceCity?.trim().isNotEmpty == true)
            ? chatState.activePlaceCity!.trim()
            : null;
    final rawPlaceName = (message.photoPlaceName?.trim().isNotEmpty == true)
        ? message.photoPlaceName!.trim()
        : (message.videoTrace?.placeName.trim().isNotEmpty == true)
            ? message.videoTrace!.placeName.trim()
            : (message.planningContext?.placeName?.trim().isNotEmpty == true)
                ? message.planningContext!.placeName!.trim()
                : (chatState.activePlaceName ?? '');
    final msgPlaceName = formatPlaceWithBranch(rawPlaceName, msgPlaceCity);
    final isComparison = message.comparisonPlaces.length >= 2;
    final otherComp = isComparison
        ? message.comparisonPlaces
            .where((c) => c.placeId.trim() != msgPlaceId)
            .toList(growable: false)
        : const <WandyPlaceCandidate>[];
    final sharesBaseNameWithOther = otherComp.any(
      (c) =>
          c.placeName.trim().isNotEmpty &&
          c.placeName.trim().toLowerCase() == rawPlaceName.toLowerCase(),
    );
    final primaryTargetTitle = sharesBaseNameWithOther
        ? (msgPlaceName.isNotEmpty
            ? msgPlaceName
            : (msgPlaceCity ?? 'địa điểm đã chọn'))
        : (rawPlaceName.isNotEmpty
            ? rawPlaceName
            : (msgPlaceName.isNotEmpty ? msgPlaceName : 'địa điểm đã chọn'));
    final primaryBtnLabel = isComparison
        ? 'Chỉ đường đến $primaryTargetTitle'
        : 'Chỉ đường';
    final primarySemanticsLabel = rawPlaceName.isNotEmpty ||
            msgPlaceName.isNotEmpty
        ? 'Chỉ đường đến $primaryTargetTitle'
        : 'Chỉ đường';

    return Padding(
      key: Key('wandy_message_poi_actions_${message.id}'),
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          Semantics(
            button: true,
            excludeSemantics: true,
            label: primarySemanticsLabel,
            child: OutlinedButton.icon(
              key: Key('wandy_message_directions_${message.id}'),
              onPressed: () => _openPlaceDirections(
                placeId: msgPlaceId,
                placeName: msgPlaceName.isNotEmpty
                    ? msgPlaceName
                    : primaryTargetTitle,
              ),
              style: OutlinedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                side: BorderSide(
                  color: AppColors.primary.withValues(alpha: 0.45),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(
                Icons.directions_outlined,
                size: 13,
                color: AppColors.primary,
              ),
              label: Text(
                primaryBtnLabel,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary,
                ),
              ),
            ),
          ),
          for (var i = 0; i < otherComp.length; i++)
            Builder(
              builder: (_) {
                final cand = otherComp[i];
                final sameBaseAsPrimary = cand.placeName.trim().isNotEmpty &&
                    cand.placeName.trim().toLowerCase() ==
                        rawPlaceName.toLowerCase();
                final otherTargetTitle = sameBaseAsPrimary
                    ? cand.displayTitle
                    : (cand.placeName.trim().isNotEmpty
                        ? cand.placeName.trim()
                        : cand.displayTitle);
                final otherBtnLabel = 'Chỉ đường đến $otherTargetTitle';
                return Semantics(
                  button: true,
                  excludeSemantics: true,
                  label: otherBtnLabel,
                  child: OutlinedButton.icon(
                    key: Key(
                      'wandy_message_compare_directions_${message.id}_$i',
                    ),
                    onPressed: () => _openPlaceDirections(
                      placeId: cand.placeId,
                      placeName: cand.displayTitle,
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      side: BorderSide(
                        color: AppColors.textSecondary.withValues(alpha: 0.4),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(
                      Icons.directions_outlined,
                      size: 13,
                      color: AppColors.textSecondary,
                    ),
                    label: Text(
                      otherBtnLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildMultiPoiStopDirectionsButtons(ChatMessage message) {
    final extracted = extractReliableSuggestedStopsFromChat(
      initialChatReply: message.content,
      planningContext: message.planningContext,
      rawPrompt: message.sourceUserPrompt,
    );
    final seenPlaceIds = <String>{};
    final actionableStops = <({String placeId, String placeName})>[];
    for (final slot in extracted) {
      final pid = slot.placeId?.trim() ?? '';
      final pname = slot.placeName?.trim() ?? '';
      if (pid.isNotEmpty && pname.isNotEmpty && seenPlaceIds.add(pid)) {
        actionableStops.add((placeId: pid, placeName: pname));
      }
    }
    if (actionableStops.length < 2) {
      for (final cand in message.comparisonPlaces) {
        final pid = cand.placeId.trim();
        final pname = cand.placeName.trim();
        if (pid.isNotEmpty && pname.isNotEmpty && seenPlaceIds.add(pid)) {
          actionableStops.add((placeId: pid, placeName: pname));
        }
      }
    }
    if (actionableStops.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: Key('wandy_multipoi_directions_row_${message.id}'),
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (var i = 0; i < actionableStops.length; i++)
            Builder(
              builder: (_) {
                final stop = actionableStops[i];
                final btnLabel = 'Chỉ đường đến ${stop.placeName}';
                return Semantics(
                  button: true,
                  excludeSemantics: true,
                  label: btnLabel,
                  child: OutlinedButton.icon(
                    key: Key('wandy_multipoi_directions_${message.id}_$i'),
                    onPressed: () => _openPlaceDirections(
                      placeId: stop.placeId,
                      placeName: stop.placeName,
                    ),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      side: BorderSide(
                        color: AppColors.primary.withValues(alpha: 0.45),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(
                      Icons.directions_outlined,
                      size: 13,
                      color: AppColors.primary,
                    ),
                    label: Text(
                      btnLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  void _selectCandidatePlaceAndAskPhotos({
    required String placeId,
    required String placeName,
    String? placeCity,
    String? placeAddress,
    List<WandyPlaceCandidate> siblingCandidates = const [],
  }) {
    final isKbOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    ref.read(chatProvider.notifier).selectDisambiguatedCandidate(
          WandyPlaceCandidate(
            placeId: placeId,
            placeName: placeName,
            city: placeCity,
            address: placeAddress,
          ),
          siblingCandidates: siblingCandidates,
          isKeyboardOpen: isKbOpen,
          askPhotos: true,
        );
  }

  Future<void> _openPlacePickerForPhotoQuery() async {
    final chosen = await showModalBottomSheet<PlaceModel>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const _WandyPlacePickerSheet(),
    );
    if (!mounted || chosen == null) return;
    _selectCandidatePlaceAndAskPhotos(
      placeId: chosen.id,
      placeName: chosen.name,
      placeCity: chosen.destinationName,
      placeAddress: chosen.address,
    );
  }

  Widget _buildPoiPhotosSection(
    ChatMessage message,
    ChatState chatState,
    ColorScheme cs,
  ) {
    final imageProviderBuilder = ref.watch(wandyPhotoImageProviderBuilder);
    final items = message.photos.take(3).toList();
    final targetPlaceId = message.photoPlaceId;
    final status = message.photoStatus;
    final msgCity = message.photoPlaceCity ?? message.contextPlaceCity;

    // 1. Place not yet identified -> let user pick a place first
    if (status == 'needs_place_selection' && items.isEmpty) {
      return Padding(
        key: Key('wandy_photo_select_place_${message.id}'),
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(height: 12, thickness: 0.8, color: AppColors.border),
            if (message.placeCandidates.isNotEmpty) ...[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < message.placeCandidates.length; i++)
                    ActionChip(
                      key: Key('wandy_photo_candidate_${message.id}_$i'),
                      avatar: const Icon(
                        Icons.place_outlined,
                        size: 14,
                        color: AppColors.primary,
                      ),
                      label: Text(
                        formatPlaceWithBranch(
                          message.placeCandidates[i].placeName,
                          message.placeCandidates[i].city,
                          streetDistinguisher:
                              message.placeCandidates[i].address,
                        ),
                        style: AppTypography.bodyS.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primary,
                        ),
                      ),
                      backgroundColor:
                          AppColors.primaryContainer.withValues(alpha: 0.5),
                      side: BorderSide(
                        color: AppColors.primary.withValues(alpha: 0.35),
                      ),
                      onPressed: () => _selectCandidatePlaceAndAskPhotos(
                        placeId: message.placeCandidates[i].placeId,
                        placeName: message.placeCandidates[i].placeName,
                        placeCity: message.placeCandidates[i].city,
                        placeAddress: message.placeCandidates[i].address,
                        siblingCandidates: message.placeCandidates,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            OutlinedButton.icon(
              key: Key('wandy_photo_open_place_picker_${message.id}'),
              onPressed: _openPlacePickerForPhotoQuery,
              style: OutlinedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                side: BorderSide(
                  color: AppColors.primary.withValues(alpha: 0.5),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(
                Icons.search_rounded,
                size: 15,
                color: AppColors.primary,
              ),
              label: const Text(
                'Chọn địa điểm',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary,
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 2. Async photo metadata loading -> text & Xem địa điểm action are immediately usable
    if (message.isLoadingPhotos && items.isEmpty) {
      return Padding(
        key: Key('wandy_photo_loading_${message.id}'),
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: AppRadius.smRadius,
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.downloading_rounded,
                size: 15,
                color: AppColors.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đang tải ảnh đã xác minh...',
                  style: AppTypography.bodyS.copyWith(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              if (targetPlaceId != null && targetPlaceId.isNotEmpty)
                OutlinedButton.icon(
                  key: Key('wandy_photo_loading_view_place_${message.id}'),
                  onPressed: () => _openPlaceDetail(targetPlaceId),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(
                    Icons.place_outlined,
                    size: 13,
                    color: AppColors.primary,
                  ),
                  label: const Text(
                    'Xem địa điểm',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    // 3. Empty verified photos state -> exact message + Xem địa điểm button
    if (items.isEmpty) {
      if (status != 'empty') return const SizedBox.shrink();
      return Padding(
        key: Key('wandy_photo_empty_${message.id}'),
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(height: 12, thickness: 0.8, color: AppColors.border),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: AppRadius.smRadius,
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.hide_image_outlined,
                        size: 16,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          kEmptyVerifiedPoiPhotosText,
                          style: AppTypography.bodyS.copyWith(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (targetPlaceId != null && targetPlaceId.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        key: Key('wandy_photo_empty_view_place_${message.id}'),
                        onPressed: () => _openPlaceDetail(targetPlaceId),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          side: BorderSide(
                            color: AppColors.primary.withValues(alpha: 0.45),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: const Icon(
                          Icons.place_outlined,
                          size: 13,
                          color: AppColors.primary,
                        ),
                        label: const Text(
                          'Xem địa điểm',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    // 4. Up to 3 verified photo cards (progressive loading + per-image fault isolation)
    return Padding(
      key: Key('wandy_photos_section_${message.id}'),
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 12, thickness: 0.8, color: AppColors.border),
          Row(
            children: [
              const Icon(
                Icons.photo_library_outlined,
                size: 14,
                color: AppColors.primary,
              ),
              const SizedBox(width: 5),
              Text(
                'Ảnh đã xác minh (${items.length})',
                style: AppTypography.label.copyWith(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Container(
              key: Key('wandy_photo_card_${message.id}_$i'),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: AppRadius.smRadius,
                border: Border.all(color: AppColors.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 148,
                    width: double.infinity,
                    child: Image(
                      key: Key('wandy_photo_image_${message.id}_$i'),
                      image: imageProviderBuilder(items[i].imageUrl),
                      fit: BoxFit.cover,
                      frameBuilder:
                          (ctx, child, frame, wasSynchronouslyLoaded) {
                        if (wasSynchronouslyLoaded || frame != null) {
                          return child;
                        }
                        return Container(
                          color: AppColors.surfaceContainer,
                          alignment: Alignment.center,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.image_outlined,
                                size: 16,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Đang tải ảnh...',
                                style: AppTypography.bodyS.copyWith(
                                  fontSize: 11.5,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                      errorBuilder: (ctx, error, stackTrace) {
                        return Container(
                          key: Key('wandy_photo_error_${message.id}_$i'),
                          color: AppColors.surfaceContainer,
                          padding: const EdgeInsets.all(8),
                          alignment: Alignment.center,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.broken_image_outlined,
                                size: 24,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Không tải được ảnh này',
                                style: AppTypography.bodyS.copyWith(
                                  fontSize: 11,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (items[i].placeName.isNotEmpty) ...[
                          Row(
                            children: [
                              const Icon(
                                Icons.place_rounded,
                                size: 13,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: _BranchPreservingSingleLineText(
                                  textKey: Key(
                                    'wandy_photo_place_${message.id}_$i',
                                  ),
                                  placeName: items[i].placeName,
                                  city: items[i].placeCity ?? msgCity,
                                  style: AppTypography.caption.copyWith(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                        ],
                        Text(
                          items[i].caption,
                          style: AppTypography.label.copyWith(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                            height: 1.35,
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if ((items[i].artist != null &&
                                items[i].artist!.isNotEmpty) ||
                            (items[i].license != null &&
                                items[i].license!.isNotEmpty)) ...[
                          const SizedBox(height: 4),
                          if (items[i].artist != null &&
                              items[i].artist!.isNotEmpty)
                            Text(
                              'Tác giả: ${items[i].artist}',
                              key: Key('wandy_photo_artist_${message.id}_$i'),
                              style: AppTypography.caption.copyWith(
                                fontSize: 11.5,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          if (items[i].license != null &&
                              items[i].license!.isNotEmpty)
                            Text(
                              'Giấy phép: ${items[i].license}',
                              key: Key('wandy_photo_license_${message.id}_$i'),
                              style: AppTypography.caption.copyWith(
                                fontSize: 11.5,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (items[i].sourceUrl.isNotEmpty)
                              InkWell(
                                key: Key('wandy_photo_source_${message.id}_$i'),
                                borderRadius: BorderRadius.circular(6),
                                onTap: () =>
                                    _launchSourceUrl(items[i].sourceUrl),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 3,
                                    horizontal: 2,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.open_in_new,
                                        size: 12,
                                        color: AppColors.primary,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          'Nguồn: ${items[i].sourceName}',
                                          style: AppTypography.bodyS.copyWith(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.primary,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            OutlinedButton.icon(
                              key: Key(
                                'wandy_photo_view_place_${message.id}_$i',
                              ),
                              onPressed: () =>
                                  _openPlaceDetail(items[i].placeId),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                side: BorderSide(
                                  color:
                                      AppColors.primary.withValues(alpha: 0.45),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              icon: const Icon(
                                Icons.place_outlined,
                                size: 12,
                                color: AppColors.primary,
                              ),
                              label: const Text(
                                'Xem địa điểm',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                            Semantics(
                              button: true,
                              excludeSemantics: true,
                              label: items[i].placeName.trim().isNotEmpty
                                  ? 'Chỉ đường đến ${items[i].placeName.trim()}'
                                  : 'Chỉ đường',
                              child: OutlinedButton.icon(
                                key: Key(
                                  'wandy_photo_directions_${message.id}_$i',
                                ),
                                onPressed: () => _openPlaceDirections(
                                  placeId: items[i].placeId,
                                  placeName: items[i].placeName,
                                ),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  side: BorderSide(
                                    color: AppColors.primary
                                        .withValues(alpha: 0.45),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.directions_outlined,
                                  size: 12,
                                  color: AppColors.primary,
                                ),
                                label: Text(
                                  items.map((e) => e.placeId).toSet().length >=
                                              2 &&
                                          items[i].placeName.trim().isNotEmpty
                                      ? 'Chỉ đường đến ${items[i].placeName.trim()}'
                                      : 'Chỉ đường',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildVideosSection(ChatMessage message, ColorScheme cs) {
    final items = message.videos.take(3).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final missingCfg = message.videoTrace?.missingConfig ?? const <String>[];
    final fallbackReason = message.videoTrace?.fallbackReason;
    String? fallbackNoticeText;
    if (missingCfg.isNotEmpty) {
      fallbackNoticeText =
          'Thiếu cấu hình tìm trực tiếp: ${missingCfg.join(', ')} · Liên kết dự phòng gắn nhãn "Video đã chọn"';
    } else if (fallbackReason == 'quota_exceeded') {
      fallbackNoticeText =
          'Đã hết hạn mức YouTube Data API v3 · Liên kết dự phòng gắn nhãn "Video đã chọn"';
    }

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Divider(height: 12, thickness: 0.8, color: AppColors.border),
          if (fallbackNoticeText != null)
            Container(
              key: Key('wandy_video_missing_config_${message.id}'),
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.accentCoralContainer.withValues(alpha: 0.45),
                borderRadius: AppRadius.smRadius,
                border: Border.all(
                  color: AppColors.accentCoral.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.info_outline,
                    size: 13,
                    color: AppColors.onAccentCoral,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      fallbackNoticeText,
                      style: AppTypography.bodyS.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.onAccentCoral,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            Container(
              key: Key('wandy_video_card_${message.id}_$i'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: AppRadius.smRadius,
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.ondemand_video_rounded,
                        size: 14,
                        color: AppColors.accentCoral,
                      ),
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: items[i].isFallback
                              ? AppColors.accentCoralContainer
                              : AppColors.primaryContainer,
                          borderRadius: AppRadius.pillRadius,
                        ),
                        child: Text(
                          items[i].badgeLabel,
                          style: AppTypography.caption.copyWith(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: items[i].isFallback
                                ? AppColors.onAccentCoral
                                : AppColors.primary,
                          ),
                        ),
                      ),
                      if (message.videoTrace != null &&
                          message.videoTrace!.placeName.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Expanded(
                          child: _BranchPreservingSingleLineText(
                            placeName: message.videoTrace!.placeName,
                            city: message.photoPlaceCity ??
                                message.contextPlaceCity,
                            style: AppTypography.caption.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    items[i].title,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                      height: 1.3,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      const Icon(
                        Icons.tv_rounded,
                        size: 12,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'Kênh: ${items[i].channelName}',
                          style: AppTypography.bodyS.copyWith(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: Key('wandy_video_open_source_${message.id}_$i'),
                        onPressed: () => _launchSourceUrl(items[i].url),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          side: BorderSide(
                            color: AppColors.primary.withValues(alpha: 0.45),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        icon: const Icon(
                          Icons.open_in_new,
                          size: 12,
                          color: AppColors.primary,
                        ),
                        label: Text(
                          items[i].openButtonLabel,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSourcesSection(
    String messageId,
    List<String> sources,
    ColorScheme cs, {
    String? placeName,
    String? placeCity,
    Map<String, String> sourceCityByUrl = const {},
  }) {
    if (sources.isEmpty) return const SizedBox.shrink();

    final isComparisonSources = sourceCityByUrl.length >= 2;
    final isGrouped = sources.length >= 2 && !isComparisonSources;
    final isExpanded = !isGrouped ||
        isComparisonSources ||
        _expandedSourceMessageIds.contains(messageId);
    final hasBranchLabel =
        !isComparisonSources && placeName != null && placeName.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: AppSpacing.xs + 2),
        const Divider(
          height: 1,
          thickness: 0.8,
          color: AppColors.border,
        ),
        const SizedBox(height: 6),
        if (isGrouped)
          InkWell(
            key: Key('wandy_toggle_sources_$messageId'),
            borderRadius: AppRadius.pillRadius,
            onTap: () {
              setState(() {
                if (_expandedSourceMessageIds.contains(messageId)) {
                  _expandedSourceMessageIds.remove(messageId);
                } else {
                  _expandedSourceMessageIds.add(messageId);
                }
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.primaryContainer.withValues(alpha: 0.45),
                borderRadius: AppRadius.pillRadius,
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.auto_stories_outlined,
                    size: 13,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    isExpanded
                        ? 'Ẩn ${sources.length} nguồn'
                        : 'Xem ${sources.length} nguồn',
                    style: AppTypography.label.copyWith(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    isExpanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 16,
                    color: AppColors.primary,
                  ),
                ],
              ),
            ),
          )
        else
          Row(
            children: [
              const Icon(
                Icons.auto_stories_outlined,
                size: 13,
                color: AppColors.textSecondary,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: hasBranchLabel
                    ? _BranchPreservingSingleLineText(
                        textKey: Key('wandy_source_place_header_$messageId'),
                        prefix: 'Nguồn đối chiếu · ',
                        placeName: placeName,
                        city: placeCity,
                        style: AppTypography.label.copyWith(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      )
                    : Text(
                        isComparisonSources
                            ? 'Nguồn đối chiếu từng nơi (${sources.length}):'
                            : 'Nguồn đối chiếu:',
                        key: Key('wandy_source_place_header_$messageId'),
                        style: AppTypography.label.copyWith(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
              ),
            ],
          ),
        if (isExpanded) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: sources
                .map(
                  (url) => _buildSourceChip(
                    url,
                    cs,
                    placeCity: sourceCityByUrl[url] ?? placeCity,
                  ),
                )
                .toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildSourceChip(
    String url,
    ColorScheme cs, {
    String? placeCity,
  }) {
    final label = _formatSourceLabel(url, placeCity: placeCity);

    return Tooltip(
      message: url,
      child: Material(
        color: AppColors.primaryContainer.withValues(alpha: 0.4),
        borderRadius: AppRadius.smRadius,
        child: InkWell(
          borderRadius: AppRadius.smRadius,
          onTap: () => _launchSourceUrl(url),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.3),
                width: 0.8,
              ),
              borderRadius: AppRadius.smRadius,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 215),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.open_in_new,
                    size: 11,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      label,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _formatSourceLabel(String url, {String? placeCity}) {
    final cleanCity = placeCity?.trim() ?? '';
    final citySuffix = cleanCity.isNotEmpty ? ' · $cleanCity' : '';
    try {
      final uri = Uri.parse(url);
      if (uri.host.contains('openstreetmap.org')) {
        final segments = uri.pathSegments;
        if (segments.length >= 2) {
          return 'OpenStreetMap$citySuffix (${segments[0]}/${segments[1]})';
        }
        return 'OpenStreetMap$citySuffix';
      }
      if (uri.host.contains('wikivoyage.org')) {
        final segments = uri.pathSegments;
        if (segments.isNotEmpty) {
          final title = Uri.decodeComponent(segments.last).replaceAll('_', ' ');
          return 'Wikivoyage: $title';
        }
        return 'Wikivoyage';
      }
      if (uri.host.contains('baotangthuvienquangninh.vn')) {
        return 'Bảo tàng – Thư viện Quảng Ninh';
      }
      if (uri.host.contains('visitdanang.travel')) {
        return 'Visit Da Nang';
      }
      if (uri.host.contains('baotangdanang.vn')) {
        return 'Bảo tàng Đà Nẵng';
      }
      if (uri.host.contains('chamdana') || uri.host.contains('chammuseum.vn')) {
        return 'Bảo tàng Điêu khắc Chăm';
      }
      if (uri.host.contains('sunworld.vn')) {
        return 'Sun World';
      }
      if (uri.host.contains('wikipedia.org')) {
        return 'Wikipedia$citySuffix';
      }
      if (uri.host.contains('wikimedia.org')) {
        return 'Wikimedia Commons$citySuffix';
      }
      if (uri.host.contains('halongbay.com.vn')) {
        return 'BQL Vịnh Hạ Long (${uri.host})';
      }
      return uri.host.isNotEmpty ? uri.host : url;
    } catch (_) {
      return 'Nguồn dữ liệu truy xuất';
    }
  }

  Future<void> _launchSourceUrl(String url) async {
    final opened = await openExternalUrlString(
      url,
      opener: ref.read(externalUriOpenerProvider),
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(citationLinkOpenFailedText),
            behavior: SnackBarBehavior.floating,
            margin: EdgeInsets.fromLTRB(16, 0, 16, 80),
          ),
        );
    }
  }

  Widget _buildLoadingBubble(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CircleAvatar(
            radius: 16,
            backgroundColor: AppColors.primaryContainer,
            child: Icon(Icons.auto_awesome, size: 16, color: AppColors.primary),
          ),
          const SizedBox(width: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.mdSmall,
            ),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(AppRadius.card),
                topRight: Radius.circular(AppRadius.card),
                bottomLeft: Radius.circular(4),
                bottomRight: Radius.circular(AppRadius.card),
              ),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(AppColors.primary),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  'Wandy đang suy nghĩ...',
                  style: AppTypography.bodyS.copyWith(
                    fontStyle: FontStyle.italic,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(ChatState chatState, ColorScheme cs) {
    final isSessionExpired =
        chatState.errorKind == WandyErrorKind.sessionExpired;
    final reqId = chatState.lastErrorRequestId;
    return Container(
      key: const Key('ai_chat_error_banner'),
      margin: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: 4,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.mdSmall,
        vertical: AppSpacing.sm,
      ),
      decoration: const BoxDecoration(
        color: AppColors.errorContainer,
        borderRadius: AppRadius.smRadius,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.error_outline, size: 18, color: AppColors.error),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  chatState.errorMessage ??
                      'Chưa gửi được câu hỏi. Bấm “Thử lại” để gửi lại.',
                  key: const Key('ai_chat_error_text'),
                  style: AppTypography.bodyS.copyWith(color: AppColors.error),
                ),
              ),
              if (isSessionExpired)
                TextButton(
                  key: const Key('ai_chat_relogin_button'),
                  onPressed: () {
                    GoRouter.maybeOf(context)?.go('/login');
                  },
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    'Đăng nhập lại',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: AppColors.error,
                    ),
                  ),
                )
              else if (chatState.lastFailedMessage != null &&
                  chatState.lastFailedMessage!.isNotEmpty)
                Semantics(
                  button: true,
                  label: 'Thử lại',
                  child: TextButton(
                    key: const Key('ai_chat_retry_button'),
                    onPressed: chatState.isLoading
                        ? null
                        : () {
                            final isKbOpen =
                                MediaQuery.viewInsetsOf(context).bottom > 0;
                            ref
                                .read(chatProvider.notifier)
                                .retryLastMessage(isKeyboardOpen: isKbOpen);
                          },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'Thử lại',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppColors.error,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (reqId != null && reqId.isNotEmpty) ...[
            const SizedBox(height: 4),
            InkWell(
              key: const Key('ai_chat_error_support_toggle'),
              onTap: () => setState(
                () => _showErrorSupportDetail = !_showErrorSupportDetail,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  _showErrorSupportDetail
                      ? 'Ẩn chi tiết hỗ trợ ▲'
                      : 'Chi tiết hỗ trợ ▼',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.error,
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                  ),
                ),
              ),
            ),
            if (_showErrorSupportDetail)
              SelectableText(
                'Mã hỗ trợ: $reqId',
                key: const Key('ai_chat_error_request_id'),
                style: AppTypography.caption.copyWith(
                  fontFamily: 'monospace',
                  color: AppColors.error,
                  fontSize: 11,
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildInputBar(
    ChatState chatState,
    ColorScheme cs, {
    bool isKeyboardOpen = false,
  }) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: AppSpacing.mdSmall,
        vertical: isKeyboardOpen ? 6 : AppSpacing.sm,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(
          top: BorderSide(color: AppColors.border),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _textController,
              builder: (context, value, _) {
                final hasText = value.text.isNotEmpty;
                return TextField(
                  key: const Key('ai_chat_input_field'),
                  controller: _textController,
                  focusNode: _focusNode,
                  textInputAction: TextInputAction.send,
                  onChanged: (nextValue) {
                    ref
                        .read(chatProvider.notifier)
                        .updateDraftForActiveScope(
                          nextValue,
                          isAutoPrefilled: false,
                        );
                  },
                  onSubmitted: (_) => _handleSend(),
                  decoration: InputDecoration(
                    hintText: 'Hỏi Wandy về du lịch Việt Nam...',
                    hintStyle: AppTypography.bodyM.copyWith(
                      color: AppColors.textTertiary,
                    ),
                    suffixIcon: hasText
                        ? IconButton(
                            key: const Key('ai_chat_clear_input_button'),
                            tooltip: 'Xóa nội dung đang gõ',
                            icon: const Icon(
                              Icons.cancel_rounded,
                              size: 18,
                              color: AppColors.textSecondary,
                            ),
                            onPressed: () {
                              _textController.clear();
                              ref
                                  .read(chatProvider.notifier)
                                  .updateDraftForActiveScope(
                                    '',
                                    isAutoPrefilled: false,
                                  );
                              _focusNode.requestFocus();
                            },
                          )
                        : null,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: isKeyboardOpen ? 8 : 10,
                    ),
                    border: const OutlineInputBorder(
                      borderRadius: AppRadius.pillRadius,
                      borderSide: BorderSide(color: AppColors.border),
                    ),
                    enabledBorder: const OutlineInputBorder(
                      borderRadius: AppRadius.pillRadius,
                      borderSide: BorderSide(color: AppColors.border),
                    ),
                    focusedBorder: const OutlineInputBorder(
                      borderRadius: AppRadius.pillRadius,
                      borderSide:
                          BorderSide(color: AppColors.primary, width: 1.5),
                    ),
                    filled: true,
                    fillColor: AppColors.background,
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Semantics(
            button: true,
            label: chatState.isLoading ? 'Đang gửi tin nhắn' : 'Gửi tin nhắn',
            child: IconButton.filled(
              key: const Key('ai_chat_send_button'),
              tooltip:
                  chatState.isLoading ? 'Đang gửi tin nhắn' : 'Gửi tin nhắn',
              style: IconButton.styleFrom(backgroundColor: AppColors.primary),
              onPressed: chatState.isLoading ? null : _handleSend,
              icon: chatState.isLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : const Icon(Icons.send_rounded, size: 20, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

class _WandyPlacePickerSheet extends ConsumerStatefulWidget {
  const _WandyPlacePickerSheet();

  @override
  ConsumerState<_WandyPlacePickerSheet> createState() =>
      _WandyPlacePickerSheetState();
}

class _WandyPlacePickerSheetState
    extends ConsumerState<_WandyPlacePickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  List<PlaceModel> _places = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPlaces();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadPlaces([String? query]) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await ref.read(placeRepositoryProvider).getPlaces(
            limit: 30,
            search: (query != null && query.trim().isNotEmpty)
                ? query.trim()
                : null,
            verifiedOnly: true,
          );
      if (!mounted) return;
      setState(() {
        _places = results;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Không thể tải danh sách địa điểm. Vui lòng thử lại.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      key: const Key('wandy_place_picker_sheet'),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.72,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.place_outlined,
                  color: AppColors.primary,
                  size: 20,
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Chọn địa điểm để xem ảnh',
                    style: AppTypography.h3,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('wandy_place_picker_search_input'),
              controller: _searchController,
              textInputAction: TextInputAction.search,
              onSubmitted: _loadPlaces,
              decoration: InputDecoration(
                hintText: 'Tìm tên bảo tàng, quán ăn, điểm tham quan...',
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward, size: 18),
                  onPressed: () => _loadPlaces(_searchController.text),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _loading
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(
                            color: AppColors.primary,
                          ),
                          SizedBox(height: 10),
                          Text(
                            'Đang tải danh sách địa điểm...',
                            style: AppTypography.caption,
                          ),
                        ],
                      ),
                    )
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: AppTypography.bodyM.copyWith(
                                  color: AppColors.error,
                                ),
                              ),
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                key: const Key('wandy_place_picker_retry'),
                                onPressed: () =>
                                    _loadPlaces(_searchController.text),
                                icon: const Icon(Icons.refresh, size: 16),
                                label: const Text('Thử lại'),
                              ),
                            ],
                          ),
                        )
                      : _places.isEmpty
                          ? const Center(
                              child: Text('Không tìm thấy địa điểm phù hợp.'),
                            )
                          : ListView.separated(
                              itemCount: _places.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (ctx, idx) {
                                final p = _places[idx];
                                final metaParts = <String>[
                                  if (p.categoryName != null &&
                                      p.categoryName!.isNotEmpty)
                                    humanizeCategoryVi(p.categoryName),
                                  if (p.destinationName != null &&
                                      p.destinationName!.isNotEmpty)
                                    p.destinationName!,
                                ];
                                return ListTile(
                                  key: Key('wandy_place_picker_item_${p.id}'),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  leading: const Icon(
                                    Icons.location_on_outlined,
                                    color: AppColors.primary,
                                  ),
                                  title: Text(
                                    p.name,
                                    style: AppTypography.bodyM.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: metaParts.isNotEmpty
                                      ? Text(
                                          metaParts.join(' · '),
                                          style: AppTypography.caption,
                                        )
                                      : null,
                                  onTap: () => Navigator.of(ctx).pop(p),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
