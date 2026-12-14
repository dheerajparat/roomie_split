import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../models/balance.dart';
import '../models/expense.dart';
import '../utils/expense_export_formatter.dart';
import '../models/room.dart';
import '../models/user.dart';
import 'ai_chat_service.dart';
import 'ai_summary_service.dart';
import 'receipt_analyzer_service.dart';

/// On-device intelligence for RoomieSplit AI Chat & Daily Summary.
///
/// Mirrors the backend's 100+ supported financial queries, split calculators,
/// what-if simulations, budget analytics, recurring bill tracking, anomaly/
/// duplicate detection, exports, payment reminders, and Hinglish/Hindi/English
/// expense drafting so the assistant works identically offline or without a key.
class LocalAiAssistant {
  static final RegExp _questionHints = RegExp(
    r'\b(who|what|which|when|how\s+much|how\s+many|total|balance|balances|'
    r'owe|owes|settlement|settle|summary|breakdown|category|categories|'
    r'recent|last|list|show|tell|explain|compare|predict|forecast|detect|identify|'
    r'analyze|analyse|suggest|recommend|report|graph|chart|budget|savings|trend|'
    r'pending|due|negative|overpaid|duplicate|duplicates|unusual|dispute|disputes|'
    r'kitna|kitne|kitni|kisko|kisne|kya|hisab|hisaab|kharch|kharcha|batao|bata|'
    r'dikhao|banao|kaun|kaunsi|kaunsa|kaha|kahan|kab|kaise|bachat|agar|'
    r'hi|hello|hey|namaste|help)\b|\?',
    caseSensitive: false,
  );

  static final RegExp _addExpenseHints = RegExp(
    r'\b(add|record|save|log|create|paid|pay|spent|spend|bought|buy|'
    r'ordered|order|kharch\s+kiya|diya|diye|kharida|laya|liya|'
    r'mangwaya|bhar\s*diya|order\s*kiya|jodo|jod|likh)\b',
    caseSensitive: false,
  );

  static final RegExp _exclusionHints = RegExp(
    r'\b(?:chh?o[dr]\s*ke|chh?o[dr]kar|ke\s+bina|ke\s+alawa|hata\s*ke|'
    r"hata\s+do|nikal\s+do|except|excluding|exclude|without|other\s+than|"
    r"leave\s+out|not\s+including|not\s+include|don'?t\s+include|do\s+not\s+include|"
    r'minus|bina)\b',
    caseSensitive: false,
  );

  static final RegExp _inclusionHints = RegExp(
    r'\b(?:only|just|sirf|bas|split\s+with|split\s+between|between|'
    r'ke\s+beech|beech|ke\s+liye|share\s+with|among|ham\s+dono|hum\s+dono)\b',
    caseSensitive: false,
  );

  static final RegExp _selfRefHints = RegExp(
    r'\b(?:me|my|myself|i|mere|mera|meri|mujhe|mujhko|main|mai|maine|'
    r'hum|ham|apne|khud)\b',
    caseSensitive: false,
  );

  static const Map<String, (String, List<String>)> _billTopics = {
    'electricity': (
      'Electricity',
      ['electricity', 'bijli', 'power bill', 'bescom', 'tata power', 'mseb', 'electric'],
    ),
    'internet': (
      'Internet / WiFi',
      ['internet', 'wifi', 'wi-fi', 'broadband', 'fiber', 'fibernet', 'airtel', 'jio', 'act'],
    ),
    'rent': (
      'Rent',
      ['rent', 'kiraya', 'house rent', 'flat rent', 'room rent', 'maintenance', 'society'],
    ),
    'gas': (
      'Gas',
      ['gas', 'cylinder', 'lpg', 'indane', 'hp gas', 'bharatgas', 'piped gas'],
    ),
    'water': (
      'Water',
      ['water', 'pani', 'paani', 'bisleri', 'tanker'],
    ),
    'maid': (
      'Maid / Cleaning',
      ['maid', 'cook', 'cleaning', 'safai', 'househelp'],
    ),
  };

  static const Map<String, String> _categoryAliases = {
    'groceries': 'Groceries',
    'grocery': 'Groceries',
    'kirana': 'Groceries',
    'ration': 'Groceries',
    'vegetables': 'Vegetables',
    'vegetable': 'Vegetables',
    'sabzi': 'Vegetables',
    'sabji': 'Vegetables',
    'food': 'Food & Dining',
    'food & dining': 'Food & Dining',
    'dining': 'Food & Dining',
    'khana': 'Food & Dining',
    'utilities': 'Utilities',
    'utility': 'Utilities',
    'bill': 'Utilities',
    'bills': 'Utilities',
    'rent': 'Rent',
    'kiraya': 'Rent',
    'household': 'Household',
    'snacks': 'Snacks',
    'snack': 'Snacks',
    'other': 'Other',
  };

  static const Map<String, int> _monthNames = {
    'jan': 1, 'january': 1,
    'feb': 2, 'february': 2,
    'mar': 3, 'march': 3,
    'apr': 4, 'april': 4,
    'may': 5,
    'jun': 6, 'june': 6,
    'jul': 7, 'july': 7,
    'aug': 8, 'august': 8,
    'sep': 9, 'sept': 9, 'september': 9,
    'oct': 10, 'october': 10,
    'nov': 11, 'november': 11,
    'dec': 12, 'december': 12,
  };

  static bool looksLikeQuestion(String message) {
    final lower = message.trim().toLowerCase();
    if (_questionHints.hasMatch(lower)) {
      final parsed = ReceiptAnalyzerService.parseReceiptText(message);
      if (_addExpenseHints.hasMatch(lower) && parsed.hasAmount) {
        return false;
      }
      return true;
    }
    return false;
  }

  /// Detects when an older unconfigured backend returned the static
  /// `"Please share the expense name and amount..."` stub for a question.
  static bool isGenericStubReply(AiChatResult result, String userMessage) {
    final lowerReply = result.reply.toLowerCase();
    final isStubText =
        lowerReply.contains('please share the expense name and amount') ||
        lowerReply.contains('i still need title, amount');
    return result.provider == 'rules' &&
        (isStubText ||
            (result.intent == 'needs_details' && looksLikeQuestion(userMessage)));
  }

  static AiChatResult respond({
    required String message,
    required String language,
    Room? room,
    required List<Expense> expenses,
    BalanceSummary? balances,
    List<Settlement> settlements = const [],
    int? currentUserId,
    AiExpenseDraft? pendingDraft,
    AiPendingAction? pendingAction,
  }) {
    final msg = message.trim();
    final lower = msg.toLowerCase();
    final isHindi = _prefersHindi(msg, language);

    // 0a. Pending action confirmation/cancellation
    if (pendingAction != null) {
      if (RegExp(
        r'^(?:haan|ha|han|yes|yep|yeah|ok|okay|thik\s+hai|theek\s+hai|done|confirm|kar\s*do)[!.\s]*$',
        caseSensitive: false,
      ).hasMatch(lower)) {
        return AiChatResult(
          reply: isHindi ? 'कन्फर्म किया जा रहा है...' : 'Confirming action...',
          intent: 'confirm_pending_action',
          missingFields: const [],
          pendingAction: pendingAction,
          provider: 'local',
        );
      }
      if (RegExp(
        r'^(?:no|nahi|nahin|cancel|mat\s+karo|chhodo|stop)[!.\s]*$',
        caseSensitive: false,
      ).hasMatch(lower)) {
        return AiChatResult(
          reply: isHindi
              ? 'ठीक है, यह एक्शन कैंसिल कर दिया गया है।'
              : 'Cancelled. No changes were made.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    // 0b. Follow-up edits or confirmation on an active pending draft
    if (pendingDraft != null && pendingDraft.isComplete) {
      final followup = _handlePendingDraftFollowup(
        msg: msg,
        lower: lower,
        isHindi: isHindi,
        draft: pendingDraft,
        room: room,
        currentUserId: currentUserId,
      );
      if (followup != null) return followup;
    }

    // 1. Greeting / Casual chat / Help
    if (RegExp(
      r'^(?:hi|hello|hey|namaste|hlo|hlw|yo|sup|help|madad|kya\s+hal|kaise\s+ho|how\s+are\s+you)[!.\s?]*$',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return AiChatResult(
        reply: isHindi
            ? 'नमस्ते! आप मुझसे बिल्कुल नॉर्मल बात कर सकते हैं — जैसे "kal raat 600 ka khana mangwaya bas rahul ko chhor ke", "iss hafte kitna kharch hua?", "agar Rahul ko ₹500 doon toh?", या "financial health report banao"।'
            : 'Hey! Talk naturally — e.g. "Ordered 600 dinner last night except Rahul", "How much did we spend this week?", "Who owes whom?", or "Financial health report".',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'^(?:thanks|thank\s+you|thx|shukriya|dhanyawad|nice|great|awesome|cool|ok|okay)[!.\s]*$',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return AiChatResult(
        reply: isHindi
            ? 'कोई बात नहीं! कुछ और खर्च जोड़ना हो या हिसाब देखना हो तो बताइए।'
            : 'Anytime! Let me know if you want to log an expense or check balances.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:kya\s+kya\s+puch|what\s+can\s+you\s+do|capabilities|features|commands)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return AiChatResult(
        reply: isHindi
            ? 'मैं ये सभी काम कर सकता हूँ:\n'
                '• खर्च जोड़ना/एडिट/डिलीट: "Aaj ₹250 grocery add karo", "Last transaction delete karo"\n'
                '• स्प्लिट कैलकुलेटर: "₹2000 4 logon mein split karo, ek ka double", "Percentage se divide karo"\n'
                '• बैलेंस व सिमुलेशन: "Kisko kitna dena hai?", "Minimum transactions?", "Agar Rahul ko ₹500 doon toh?"\n'
                '• बजट व बिल्स: "Monthly budget ₹15000 set karo", "Pending bills?", "3 months electricity compare"\n'
                '• रिपोर्ट व स्मार्ट AI: "Monthly graph", "Duplicate detect karo", "Financial health report"'
            : 'I can help with:\n'
                '• Expenses: "Add ₹250 grocery today", "Delete last transaction", "Last month expenses"\n'
                '• Split Math: "Split ₹2000 among 4 with one double share", "Split 50% 30% 20%"\n'
                '• Balances & What-If: "Who owes whom?", "Minimum transactions?", "If I pay Rahul ₹500?"\n'
                '• Budgets & Bills: "Set monthly budget ₹15000", "Pending bills?", "Compare 3 months electricity"\n'
                '• Reports & Diagnostics: "Monthly expense graph", "Find duplicates", "Financial health report"',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    final sortedExpenses = [...expenses]
      ..sort((a, b) => b.expenseDate.compareTo(a.expenseDate));
    final ctx = _buildContext(
      room: room,
      expenses: sortedExpenses,
      balances: balances,
      settlements: settlements,
      currentUserId: currentUserId,
    );

    // 1b. Natural-language commands (export, reminder, delete/move/budget/settle actions)
    final cmdResp = _handleCommands(
      msg: msg,
      lower: lower,
      isHindi: isHindi,
      ctx: ctx,
    );
    if (cmdResp != null) return cmdResp;

    // 1c. Simulations & Split Math Calculators
    final simResp = _handleSimulationsAndCalculators(
      msg: msg,
      lower: lower,
      isHindi: isHindi,
      ctx: ctx,
    );
    if (simResp != null) return simResp;

    // 1d. Expense creation draft when message is an expense log command (not a question)
    final earlyParsed = ReceiptAnalyzerService.parseReceiptText(msg);
    final isExpenseCreationCmd =
        !looksLikeQuestion(msg) &&
        earlyParsed.hasTitle &&
        earlyParsed.hasAmount;
    final explicitLogWithExpense =
        earlyParsed.hasTitle &&
        earlyParsed.hasAmount &&
        (_addExpenseHints.hasMatch(lower) ||
            (RegExp(r'\bexpense\b', caseSensitive: false).hasMatch(lower) &&
                _extractRupeeAmount(msg) != null));
    if (isExpenseCreationCmd || explicitLogWithExpense) {
      return _buildDraftResult(
        msg: msg,
        lower: lower,
        isHindi: isHindi,
        parsed: earlyParsed,
        room: room,
        currentUserId: currentUserId,
      );
    }

    // 2. Advanced Diagnostics & Forecasts (Q94–Q100, Q80)
    final advResp = _handleAdvancedDiagnostics(
      msg: msg,
      lower: lower,
      isHindi: isHindi,
      ctx: ctx,
    );
    if (advResp != null) return advResp;

    // 3. Smart Recommendations (Q71–Q79)
    final recResp = _handleRecommendations(
      lower: lower,
      isHindi: isHindi,
      ctx: ctx,
    );
    if (recResp != null) return recResp;

    // 4. Budget Management (Q41–Q50)
    final budgetResp = _handleBudgetQueries(
      lower: lower,
      isHindi: isHindi,
      ctx: ctx,
    );
    if (budgetResp != null) return budgetResp;

    // 5. Bill & Utility Management (Q51–Q60)
    final billResp = _handleBillQueries(
      msg: msg,
      lower: lower,
      isHindi: isHindi,
      ctx: ctx,
    );
    if (billResp != null) return billResp;

    // 6. Analytics & Reports (Q61–Q70, Q3, Q6)
    final analyticsResp = _handleAnalyticsQueries(
      lower: lower,
      isHindi: isHindi,
      ctx: ctx,
    );
    if (analyticsResp != null) return analyticsResp;

    // 7. Balances & Settlements (Q16, Q17, Q21–Q40)
    final balResp = _handleBalanceAndSettlementQueries(
      msg: msg,
      lower: lower,
      isHindi: isHindi,
      ctx: ctx,
    );
    if (balResp != null) return balResp;

    // 8. Expense Management & Search (Q1–Q10, Q18, Q63, Q89, Q90)
    final expResp = _handleExpenseQueries(
      msg: msg,
      lower: lower,
      isHindi: isHindi,
      ctx: ctx,
    );
    if (expResp != null) return expResp;

    // 9. Parse expense draft locally as fallback
    if (earlyParsed.hasTitle && earlyParsed.hasAmount) {
      return _buildDraftResult(
        msg: msg,
        lower: lower,
        isHindi: isHindi,
        parsed: earlyParsed,
        room: room,
        currentUserId: currentUserId,
      );
    }

    return AiChatResult(
      reply: isHindi
          ? 'मैं बैलेंस ("Who owes whom?"), खर्च सारांश ("Total this month?"), बजट, बिल्स, स्प्लिट कैलकुलेशन बता सकता हूँ या नया खर्च जोड़ सकता हूँ (जैसे "Blinkit ₹450 today")।'
          : 'Try asking "Who owes whom?", "Total this month?", "Weekly report", "Financial health report", or say "Blinkit ₹450 today" to add an expense.',
      intent: 'answer',
      missingFields: const [],
      provider: 'local',
    );
  }

  // ────────────────────────── CONTEXT BUILDER ──────────────────────────

  static _RoomCtx _buildContext({
    required Room? room,
    required List<Expense> expenses,
    required BalanceSummary? balances,
    required List<Settlement> settlements,
    required int? currentUserId,
  }) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final weekStart = today.subtract(const Duration(days: 6));
    final prevWeekStart = today.subtract(const Duration(days: 13));
    final prevWeekEnd = today.subtract(const Duration(days: 7));
    final lastYm = _shiftMonth(today.year, today.month, -1);

    final members = <User>[];
    final seenIds = <int>{};
    if (room != null) {
      for (final m in room.memberships.where((m) => m.status == 'ACCEPTED')) {
        if (seenIds.add(m.userId)) members.add(m.user);
      }
    }
    if (balances != null) {
      for (final mb in balances.memberBalances) {
        if (seenIds.add(mb.userId)) members.add(mb.user);
      }
    }
    for (final e in expenses) {
      if (seenIds.add(e.paidById)) members.add(e.paidBy);
      for (final s in e.splits) {
        if (seenIds.add(s.userId)) members.add(s.user);
      }
    }

    bool sameDay(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;

    final monthExps = expenses
        .where((e) => e.expenseDate.year == today.year && e.expenseDate.month == today.month)
        .toList();
    final lastMonthExps = expenses
        .where((e) => e.expenseDate.year == lastYm.$1 && e.expenseDate.month == lastYm.$2)
        .toList();
    final weekExps = expenses
        .where((e) => !DateTime(e.expenseDate.year, e.expenseDate.month, e.expenseDate.day).isBefore(weekStart))
        .toList();
    final prevWeekExps = expenses.where((e) {
      final d = DateTime(e.expenseDate.year, e.expenseDate.month, e.expenseDate.day);
      return !d.isBefore(prevWeekStart) && !d.isAfter(prevWeekEnd);
    }).toList();
    final todayExps = expenses.where((e) => sameDay(e.expenseDate, today)).toList();
    final yesterdayExps = expenses.where((e) => sameDay(e.expenseDate, yesterday)).toList();

    Map<String, double> catMap(List<Expense> list) {
      final map = <String, double>{};
      for (final e in list) {
        map[e.category] = (map[e.category] ?? 0) + e.amount;
      }
      final entries = map.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      return Map.fromEntries(entries);
    }

    final months6 = <_MonthStat>[];
    for (var offset = -5; offset <= 0; offset++) {
      final ym = _shiftMonth(today.year, today.month, offset);
      final list = expenses
          .where((e) => e.expenseDate.year == ym.$1 && e.expenseDate.month == ym.$2)
          .toList();
      final tot = list.fold<double>(0, (s, e) => s + e.amount);
      final cats = catMap(list);
      months6.add(
        _MonthStat(
          year: ym.$1,
          month: ym.$2,
          label: DateFormat('MMM yyyy').format(DateTime(ym.$1, ym.$2)),
          total: tot,
          count: list.length,
          categories: cats,
          topCategory: cats.isNotEmpty ? cats.keys.first : null,
        ),
      );
    }

    final duplicates = <(Expense, Expense)>[];
    final sortedAsc = [...expenses]
      ..sort((a, b) => a.expenseDate.compareTo(b.expenseDate));
    for (var i = 0; i < sortedAsc.length; i++) {
      final a = sortedAsc[i];
      final na = _norm(a.title);
      for (var j = i + 1; j < sortedAsc.length; j++) {
        final b = sortedAsc[j];
        if (b.expenseDate.difference(a.expenseDate).inDays > 2) break;
        if ((a.amount - b.amount).abs() <= 1.0) {
          final nb = _norm(b.title);
          if (na.isNotEmpty &&
              nb.isNotEmpty &&
              (na == nb || na.contains(nb) || nb.contains(na))) {
            duplicates.add((a, b));
          }
        }
      }
    }

    final anomalies = <(Expense, String)>[];
    if (expenses.length >= 4) {
      final mean = expenses.fold<double>(0, (s, e) => s + e.amount) / expenses.length;
      final variance =
          expenses.fold<double>(0, (s, e) => s + math.pow(e.amount - mean, 2)) /
              expenses.length;
      final std = math.sqrt(variance);
      final catSum = <String, double>{};
      final catCnt = <String, int>{};
      for (final e in expenses) {
        catSum[e.category] = (catSum[e.category] ?? 0) + e.amount;
        catCnt[e.category] = (catCnt[e.category] ?? 0) + 1;
      }
      for (final e in expenses) {
        if (e.category == 'Rent' && (catCnt['Rent'] ?? 0) <= 1) continue;
        final cAvg = (catSum[e.category] ?? mean) / math.max(1, catCnt[e.category] ?? 1);
        final thresh = math.max(mean + 1.5 * std, cAvg * 2.2);
        if (e.amount > thresh && e.amount >= 500) {
          anomalies.add((e, '₹${e.amount.toStringAsFixed(0)} vs avg ₹${cAvg.toStringAsFixed(0)}'));
        }
      }
    }

    final recurring = <String, _RecurringBill>{};
    for (final entry in _billTopics.entries) {
      final matched = expenses.where((e) => _matchesTopic(e, entry.key)).toList();
      if (matched.isEmpty) continue;
      final latest = matched.first;
      final curM = matched
          .where((e) => e.expenseDate.year == today.year && e.expenseDate.month == today.month)
          .toList();
      final lastM = matched
          .where((e) => e.expenseDate.year == lastYm.$1 && e.expenseDate.month == lastYm.$2)
          .toList();
      final avgAmt = matched.fold<double>(0, (s, e) => s + e.amount) / matched.length;
      final avgDay = (matched.take(6).fold<int>(0, (s, e) => s + e.expenseDate.day) /
              math.min(6, matched.length))
          .round();
      final daysInM = DateTime(today.year, today.month + 1, 0).day;
      var dueDate = DateTime(today.year, today.month, avgDay.clamp(1, daysInM));
      if (curM.isNotEmpty || dueDate.isBefore(today)) {
        final nextYm = _shiftMonth(today.year, today.month, 1);
        final nextDays = DateTime(nextYm.$1, nextYm.$2 + 1, 0).day;
        dueDate = DateTime(nextYm.$1, nextYm.$2, avgDay.clamp(1, nextDays));
      }
      recurring[entry.key] = _RecurringBill(
        label: entry.value.$1,
        latest: latest,
        avgAmount: avgAmt,
        currentMonth: curM,
        lastMonth: lastM,
        paidThisMonth: curM.isNotEmpty,
        nextDueDate: dueDate,
      );
    }

    final monthTotal = monthExps.fold<double>(0, (s, e) => s + e.amount);
    final lastMonthTotal = lastMonthExps.fold<double>(0, (s, e) => s + e.amount);
    final daysInMonth = DateTime(today.year, today.month + 1, 0).day;
    final pastNonZero = months6
        .take(5)
        .where((m) => m.total > 0)
        .map((m) => m.total)
        .toList();
    double suggestedBudget;
    if (pastNonZero.isNotEmpty) {
      final avgPast = pastNonZero.reduce((a, b) => a + b) / pastNonZero.length;
      suggestedBudget = ((math.max(avgPast * 1.05, monthTotal) / 100).round() * 100).toDouble();
    } else if (monthTotal > 0) {
      final fixed = monthExps
          .where((e) => e.category == 'Rent' || e.category == 'Utilities')
          .fold<double>(0, (s, e) => s + e.amount);
      final variable = math.max(0.0, monthTotal - fixed);
      final proj = fixed + (variable / math.max(1, today.day)) * daysInMonth;
      suggestedBudget = math.max(1000.0, ((proj * 1.05 / 100).round() * 100).toDouble());
    } else {
      suggestedBudget = math.max(5000.0, math.max(1, members.length) * 5000.0);
    }

    return _RoomCtx(
      room: room,
      today: today,
      yesterday: yesterday,
      lastYm: lastYm,
      daysInMonth: daysInMonth,
      daysElapsed: today.day,
      daysRemaining: daysInMonth - today.day,
      members: members,
      expenses: expenses,
      monthExps: monthExps,
      lastMonthExps: lastMonthExps,
      weekExps: weekExps,
      prevWeekExps: prevWeekExps,
      todayExps: todayExps,
      yesterdayExps: yesterdayExps,
      monthTotal: monthTotal,
      lastMonthTotal: lastMonthTotal,
      weekTotal: weekExps.fold<double>(0, (s, e) => s + e.amount),
      prevWeekTotal: prevWeekExps.fold<double>(0, (s, e) => s + e.amount),
      todayTotal: todayExps.fold<double>(0, (s, e) => s + e.amount),
      yesterdayTotal: yesterdayExps.fold<double>(0, (s, e) => s + e.amount),
      catsAll: catMap(expenses),
      catsMonth: catMap(monthExps),
      catsLastMonth: catMap(lastMonthExps),
      months6: months6,
      duplicates: duplicates,
      anomalies: anomalies,
      recurring: recurring,
      monthlyBudget: room?.monthlyBudget,
      categoryBudgets: room?.categoryBudgets ?? const {},
      suggestedBudget: suggestedBudget,
      balances: balances,
      settlements: settlements,
      verifiedSettlements: settlements.where((s) => s.isVerified).toList(),
      pendingSettlements: settlements.where((s) => !s.isVerified).toList(),
      currentUserId: currentUserId,
    );
  }

  // ────────────────────────── COMMANDS & EXPORTS ──────────────────────────

  static AiChatResult? _handleCommands({
    required String msg,
    required String lower,
    required bool isHindi,
    required _RoomCtx ctx,
  }) {
    // Q84: Delete last transaction
    if (RegExp(
      r'\b(?:delete|remove|hatao|hata\s+do|mitao)\b.*\b(?:last|aakhri|akhri|latest|recent)\b|'
      r'\b(?:last|aakhri|akhri|latest)\b.*\b(?:transaction|expense|entry|kharch)\b.*\b(?:delete|remove|hatao|hata\s+do)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.expenses.isEmpty) {
        return AiChatResult(
          reply: isHindi
              ? 'कोई खर्च मौजूद नहीं है जिसे हटाया जा सके।'
              : 'There are no expenses in this room to delete.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final target = ctx.expenses.first;
      if (ctx.currentUserId != null && target.paidById != ctx.currentUserId) {
        return AiChatResult(
          reply: isHindi
              ? 'आख़िरी खर्च "${target.title}" (₹${target.amount.toStringAsFixed(0)}) ${target.paidBy.fullName} ने पे किया था, इसलिए केवल वही इसे डिलीट कर सकते हैं।'
              : 'The last expense "${target.title}" (₹${target.amount.toStringAsFixed(0)}) was paid by ${target.paidBy.fullName}. Only the payer can delete it.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      return AiChatResult(
        reply: isHindi
            ? 'क्या आप यह आख़िरी खर्च डिलीट करना चाहते हैं?\n• ${target.title} — ₹${target.amount.toStringAsFixed(2)} (${DateFormat('yyyy-MM-dd').format(target.expenseDate)})\nकन्फर्म करने के लिए Confirm दबाएँ।'
            : 'Confirm deleting your last expense?\n• ${target.title} — ₹${target.amount.toStringAsFixed(2)} (${DateFormat('yyyy-MM-dd').format(target.expenseDate)})',
        intent: 'confirm_action',
        missingFields: const [],
        pendingAction: AiPendingAction(
          actionType: 'delete_expense',
          targetId: target.id,
          summary: 'Delete "${target.title}" (₹${target.amount.toStringAsFixed(2)})',
          payload: {
            'expense_id': target.id,
            'local_id': target.localId,
            'title': target.title,
            'amount': target.amount,
          },
        ),
        provider: 'local',
      );
    }

    // Q85: Move / recategorize expense
    if (RegExp(
          r'\b(?:move|shift|recategorize|category\s+change|change\s+category|bhejo|daal\s+do|kar\s+do)\b',
          caseSensitive: false,
        ).hasMatch(lower) &&
        RegExp(
          r'\b(?:category|groceries|grocery|food|dining|utilities|rent|household|snacks|vegetables|other)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      String? targetCat;
      final toMatch = RegExp(
        r'\b(?:to|into|in|mein|me)\s+(groceries|grocery|vegetables|vegetable|food\s*&?\s*dining|food|dining|utilities|utility|rent|household|snacks|snack|other)\b',
        caseSensitive: false,
      ).firstMatch(lower);
      if (toMatch != null) {
        targetCat = _categoryAliases[toMatch.group(1)!.trim()];
      }
      if (targetCat != null && ctx.expenses.isNotEmpty) {
        final amt = _extractRupeeAmount(msg) ?? _extractNumbers(msg).firstOrNull;
        var candidates = ctx.expenses;
        if (amt != null) {
          final amtHits = candidates.where((e) => (e.amount - amt).abs() <= 1.0).toList();
          if (amtHits.isNotEmpty) candidates = amtHits;
        }
        final target = candidates.first;
        return AiChatResult(
          reply: isHindi
              ? 'क्या आप "${target.title}" (₹${target.amount.toStringAsFixed(0)}) को ${target.category} से $targetCat में मूव करना चाहते हैं?'
              : 'Confirm moving "${target.title}" (₹${target.amount.toStringAsFixed(0)}) from ${target.category} to $targetCat?',
          intent: 'confirm_action',
          missingFields: const [],
          pendingAction: AiPendingAction(
            actionType: 'update_expense',
            targetId: target.id,
            summary: 'Move "${target.title}" from ${target.category} → $targetCat',
            payload: {'expense_id': target.id, 'category': targetCat},
          ),
          provider: 'local',
        );
      }
    }

    // Budget set command
    if (RegExp(
          r'\b(?:set|update|fix|rakh|rakhna|rakho|karo|kar\s*do)\b',
          caseSensitive: false,
        ).hasMatch(lower) &&
        RegExp(r'\bbudget\b', caseSensitive: false).hasMatch(lower)) {
      final amt =
          _extractRupeeAmount(msg) ??
          _extractNumbers(msg).where((n) => n >= 100).firstOrNull;
      if (amt != null && amt > 0) {
        final cat = _detectCategory(lower);
        final payload = cat != null
            ? {'category_budgets': {cat: amt}}
            : {'monthly_budget': amt};
        final label = cat != null ? '$cat budget' : 'Monthly room budget';
        return AiChatResult(
          reply: isHindi
              ? '$label ₹${amt.toStringAsFixed(0)} सेट करने के लिए कन्फर्म करें।'
              : 'Confirm setting $label to ₹${amt.toStringAsFixed(0)}?',
          intent: 'confirm_action',
          missingFields: const [],
          pendingAction: AiPendingAction(
            actionType: 'set_budget',
            summary: 'Set $label to ₹${amt.toStringAsFixed(0)}',
            payload: payload,
          ),
          provider: 'local',
        );
      }
    }

    // Q87: Export expenses CSV
    if (RegExp(
      r'\b(?:export|csv|download\s+expenses|excel|sheet)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final targetExps = RegExp(
        r'\blast\s+month|pichhle\s+mahine\b',
        caseSensitive: false,
      ).hasMatch(lower)
          ? ctx.lastMonthExps
          : (RegExp(
                  r'\bthis\s+month|is\s+month|iss\s+mahine\b',
                  caseSensitive: false,
                ).hasMatch(lower)
                ? ctx.monthExps
                : ctx.expenses);
      final csv = ExpenseExportFormatter.formatCsv(targetExps, includeId: true);
      final total = targetExps.fold<double>(0, (s, e) => s + e.amount);
      final preview = targetExps.isEmpty
          ? '(No expenses in this period)'
          : targetExps
                .take(8)
                .map(
                  (e) =>
                      '• ${DateFormat('yyyy-MM-dd').format(e.expenseDate)} | ${e.title} | ₹${e.amount.toStringAsFixed(0)} | Paid by ${e.paidBy.fullName} | Split: ${ExpenseExportFormatter.formatSplitParticipants(e)}',
                )
                .join('\n');
      return AiChatResult(
        reply: isHindi
            ? 'एक्सपोर्ट तैयार है (${targetExps.length} खर्च, कुल ₹${total.toStringAsFixed(2)}):\n$preview\n\nनीचे Copy CSV बटन का उपयोग करें।'
            : 'Export ready (${targetExps.length} expenses, total ₹${total.toStringAsFixed(2)}):\n$preview\n\nUse the Copy CSV button below.',
        intent: 'answer',
        missingFields: const [],
        exportData: csv,
        provider: 'local',
      );
    }

    // Q88: Payment reminder
    if (RegExp(
      r'\b(?:reminder|remind|yaad\s+dila|message\s+bhej|bhejo)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final settlements = ctx.balances?.suggestedSettlements ?? const <DebtTransaction>[];
      final mentioned = _findMentionedUsers(ctx.members, msg)
          .where((u) => u.id != ctx.currentUserId)
          .firstOrNull;
      if (mentioned != null) {
        final due =
            settlements
                .where(
                  (s) =>
                      s.fromUser.id == mentioned.id &&
                      s.toUser.id == ctx.currentUserId,
                )
                .firstOrNull ??
            settlements.where((s) => s.fromUser.id == mentioned.id).firstOrNull;
        if (due == null) {
          return AiChatResult(
            reply: isHindi
                ? '${mentioned.fullName} पर अभी कोई पेंडिंग पेमेंट नहीं है।'
                : '${mentioned.fullName} has no pending payment right now.',
            intent: 'answer',
            missingFields: const [],
            provider: 'local',
          );
        }
        final shareMsg =
            'Hi ${due.fromUser.fullName.split(' ').first}, gentle reminder from RoomieSplit: ₹${due.amount.toStringAsFixed(2)} is pending to ${due.toUser.fullName}. Please settle when convenient!';
        return AiChatResult(
          reply: isHindi
              ? '${due.fromUser.fullName} के लिए पेमेंट रिमाइंडर तैयार है:\n"$shareMsg"'
              : 'Ready-to-send reminder for ${due.fromUser.fullName}:\n"$shareMsg"',
          intent: 'answer',
          missingFields: const [],
          shareText: shareMsg,
          provider: 'local',
        );
      } else if (settlements.isNotEmpty) {
        final lines = settlements
            .map((s) => '• ${s.fromUser.fullName} → ${s.toUser.fullName}: ₹${s.amount.toStringAsFixed(2)}')
            .join('\n');
        return AiChatResult(
          reply: 'Pending payment reminders:\n$lines',
          intent: 'answer',
          missingFields: const [],
          shareText: 'RoomieSplit Pending Payments:\n$lines',
          provider: 'local',
        );
      }
    }

    return null;
  }

  // ────────────────────────── SIMULATIONS & SPLIT MATH ──────────────────────────

  static AiChatResult? _handleSimulationsAndCalculators({
    required String msg,
    required String lower,
    required bool isHindi,
    required _RoomCtx ctx,
  }) {
    final n = math.max(1, ctx.members.length);

    // Q28 / Q35: What-if payment balance simulation
    if (RegExp(r'\b(?:agar|if)\b', caseSensitive: false).hasMatch(lower) &&
        RegExp(
          r'\b(?:balance|kya\s+hoga|kya\s+change|hoga|change|bachega)\b',
          caseSensitive: false,
        ).hasMatch(lower) &&
        !RegExp(
          r'\b(?:rent|roommate|chhod|leave|add|save|daily)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final other = _findMentionedUsers(ctx.members, msg)
          .where((u) => u.id != ctx.currentUserId)
          .firstOrNull;
      final amt = _extractRupeeAmount(msg) ?? _extractNumbers(msg).firstOrNull;
      if (other != null && amt != null && amt > 0 && ctx.balances != null) {
        final curMy = ctx.balances!.memberBalances
                .where((m) => m.userId == ctx.currentUserId)
                .firstOrNull
                ?.netBalance ??
            0.0;
        final curOther = ctx.balances!.memberBalances
                .where((m) => m.userId == other.id)
                .firstOrNull
                ?.netBalance ??
            0.0;
        final otherPaysMe =
            RegExp(r'\b(?:mujhe|mujhko|me|to\s+me)\b', caseSensitive: false)
                .hasMatch(lower) &&
            !RegExp(
              r'\b(?:main|mai|i)\s+.*\bko\b',
              caseSensitive: false,
            ).hasMatch(lower);
        final newMy = otherPaysMe ? curMy - amt : curMy + amt;
        final newOther = otherPaysMe ? curOther + amt : curOther - amt;
        final desc = otherPaysMe
            ? '${other.fullName} pays you ₹${amt.toStringAsFixed(2)}'
            : 'You pay ${other.fullName} ₹${amt.toStringAsFixed(2)}';
        return AiChatResult(
          reply: isHindi
              ? 'सिमुलेशन ($desc):\n• आपका बैलेंस: ${curMy.toStringAsFixed(2)} → ${newMy.toStringAsFixed(2)}\n• ${other.fullName} का बैलेंस: ${curOther.toStringAsFixed(2)} → ${newOther.toStringAsFixed(2)}'
              : 'Simulation ($desc):\n• Your balance: ${curMy.toStringAsFixed(2)} → ${newMy.toStringAsFixed(2)}\n• ${other.fullName}: ${curOther.toStringAsFixed(2)} → ${newOther.toStringAsFixed(2)}',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    // Q91: Roommate leaves
    if (RegExp(
          r'\b(?:chh?o[dr]\s*de|leave|leaves|move\s+out|nikal\s+jaye)\b',
          caseSensitive: false,
        ).hasMatch(lower) &&
        RegExp(
          r'\b(?:roommate|member|person|banda|ek|someone)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      if (n <= 1) {
        return AiChatResult(
          reply: isHindi
              ? 'रूम में अभी केवल 1 सदस्य है।'
              : 'There is only 1 active member in this room right now.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final base = ctx.monthTotal > 0
          ? ctx.monthTotal
          : (ctx.lastMonthTotal > 0 ? ctx.lastMonthTotal : ctx.suggestedBudget);
      final oldShare = base / n;
      final newShare = base / (n - 1);
      final diff = newShare - oldShare;
      return AiChatResult(
        reply: isHindi
            ? 'अगर 1 रूममेट रूम छोड़ देता है ($n → ${n - 1} सदस्य):\n• पुराने रिकॉर्ड व बैलेंस वही रहेंगे।\n• प्रति व्यक्ति हिस्सा ₹${oldShare.toStringAsFixed(0)} से बढ़कर ₹${newShare.toStringAsFixed(0)} (+₹${diff.toStringAsFixed(0)}) हो जाएगा।'
            : 'If 1 roommate leaves ($n → ${n - 1} members):\n• Past splits remain unchanged (settle dues before leaving).\n• Per-person share rises from ₹${oldShare.toStringAsFixed(0)} to ₹${newShare.toStringAsFixed(0)} (+₹${diff.toStringAsFixed(0)}).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    // Q92: New roommate joins
    if (RegExp(
          r'\b(?:naya\s+roommate|new\s+roommate|new\s+member|add\s+karne\s+par|join)\b',
          caseSensitive: false,
        ).hasMatch(lower) &&
        RegExp(
          r'\b(?:budget|expense|kharch|share|change)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final base = ctx.monthlyBudget ??
          (ctx.monthTotal > 0 ? ctx.monthTotal : ctx.suggestedBudget);
      final fixed = ctx.monthExps
          .where((e) => e.category == 'Rent' || e.category == 'Utilities')
          .fold<double>(0, (s, e) => s + e.amount);
      final variable = math.max(0.0, base - fixed);
      final newN = n + 1;
      final newTotal = fixed + variable * (newN / n);
      return AiChatResult(
        reply: isHindi
            ? 'नया रूममेट जुड़ने पर ($n → $newN सदस्य):\n• फिक्स्ड खर्च (₹${fixed.toStringAsFixed(0)}) $newN लोगों में बंटेगा।\n• अनुमानित कुल बजट: ₹${base.toStringAsFixed(0)} → ₹${newTotal.toStringAsFixed(0)} (प्रति व्यक्ति: ₹${(base / n).toStringAsFixed(0)} → ₹${(newTotal / newN).toStringAsFixed(0)})।'
            : 'Adding 1 new roommate ($n → $newN members):\n• Fixed costs (~₹${fixed.toStringAsFixed(0)}) split across $newN, lowering per-person fixed share.\n• Estimated monthly budget: ₹${base.toStringAsFixed(0)} → ₹${newTotal.toStringAsFixed(0)} (per person: ₹${(base / n).toStringAsFixed(0)} → ₹${(newTotal / newN).toStringAsFixed(0)}).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    // Q93: Rent increase simulation
    if (RegExp(r'\brent\b', caseSensitive: false).hasMatch(lower) &&
        RegExp(
          r'\b(?:increase|badh|badhega|hike|zyada)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final delta = _extractRupeeAmount(msg) ?? _extractNumbers(msg).firstOrNull;
      if (delta != null && delta > 0) {
        final oldRent = ctx.recurring['rent']?.latest.amount ?? 0.0;
        final extraPer = delta / n;
        if (oldRent > 0) {
          return AiChatResult(
            reply: isHindi
                ? 'रेंट ₹${delta.toStringAsFixed(0)} बढ़ने पर ($n रूममेट्स):\n• पुराना रेंट: ₹${oldRent.toStringAsFixed(0)} (₹${(oldRent / n).toStringAsFixed(2)}/व्यक्ति)\n• नया रेंट: ₹${(oldRent + delta).toStringAsFixed(0)} (₹${((oldRent + delta) / n).toStringAsFixed(2)}/व्यक्ति)\n• हर व्यक्ति का हिस्सा +₹${extraPer.toStringAsFixed(2)}/माह बढ़ेगा।'
                : 'If rent increases by ₹${delta.toStringAsFixed(0)} ($n roommates):\n• Current rent: ₹${oldRent.toStringAsFixed(0)} (₹${(oldRent / n).toStringAsFixed(2)}/person)\n• New rent: ₹${(oldRent + delta).toStringAsFixed(0)} (₹${((oldRent + delta) / n).toStringAsFixed(2)}/person)\n• Each person pays +₹${extraPer.toStringAsFixed(2)}/month.',
            intent: 'answer',
            missingFields: const [],
            provider: 'local',
          );
        }
        return AiChatResult(
          reply: isHindi
              ? '₹${delta.toStringAsFixed(0)} बढ़ने पर $n रूममेट्स में हर व्यक्ति का हिस्सा +₹${extraPer.toStringAsFixed(2)}/माह बढ़ेगा।'
              : 'A ₹${delta.toStringAsFixed(0)} rent hike adds +₹${extraPer.toStringAsFixed(2)}/month per person across $n roommates.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    // Q46: Daily spend -> monthly projection
    if (RegExp(r'\bdaily\b|\broz\b|\bhar\s+din\b', caseSensitive: false)
            .hasMatch(lower) &&
        RegExp(r'\b(?:kharch|spend|expense|monthly)\b', caseSensitive: false)
            .hasMatch(lower) &&
        !RegExp(r'\baverage\b', caseSensitive: false).hasMatch(lower)) {
      final daily = _extractRupeeAmount(msg) ?? _extractNumbers(msg).firstOrNull;
      if (daily != null && daily > 0) {
        return AiChatResult(
          reply: isHindi
              ? 'रोज़ ₹${daily.toStringAsFixed(0)} खर्च करने पर:\n• साप्ताहिक: ₹${(daily * 7).toStringAsFixed(0)}\n• मासिक (30 दिन): ₹${(daily * 30).toStringAsFixed(0)}\n• प्रति रूममेट ($n लोग): ₹${(daily * 30 / n).toStringAsFixed(2)}/माह\n• सालाना: ₹${(daily * 365).toStringAsFixed(0)}'
              : 'At ₹${daily.toStringAsFixed(0)}/day:\n• Weekly: ₹${(daily * 7).toStringAsFixed(0)}\n• Monthly (30d): ₹${(daily * 30).toStringAsFixed(0)}\n• Per roommate ($n): ₹${(daily * 30 / n).toStringAsFixed(2)}/month\n• Yearly: ₹${(daily * 365).toStringAsFixed(0)}',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    // Q77: Daily savings -> yearly projection
    if (RegExp(r'\bdaily\b|\broz\b|\bhar\s+din\b', caseSensitive: false)
            .hasMatch(lower) &&
        RegExp(r'\b(?:save|bacha|bachat|savings)\b', caseSensitive: false)
            .hasMatch(lower)) {
      final daily = _extractRupeeAmount(msg) ?? _extractNumbers(msg).firstOrNull;
      if (daily != null && daily > 0) {
        return AiChatResult(
          reply: isHindi
              ? 'रोज़ ₹${daily.toStringAsFixed(0)} बचाने पर:\n• मासिक (30 दिन): ₹${(daily * 30).toStringAsFixed(0)}\n• सालाना (365 दिन): ₹${(daily * 365).toStringAsFixed(0)}!'
              : 'Saving ₹${daily.toStringAsFixed(0)}/day yields:\n• Monthly (30d): ₹${(daily * 30).toStringAsFixed(0)}\n• Yearly (365d): ₹${(daily * 365).toStringAsFixed(0)}!',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    // Q13: "Agar main ₹500 pay karta hoon toh baaki log kitna denge?"
    if (RegExp(
      r'\b(?:agar|if)\b.*\b(?:pay|diya|kharch)\b.*\b(?:baaki|baki|others|rest|kitna\s+denge|owe)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final amt = _extractRupeeAmount(msg) ?? _extractNumbers(msg).firstOrNull;
      if (amt != null && amt > 0) {
        final per = amt / n;
        final others = math.max(0, n - 1);
        final recv = amt - per;
        return AiChatResult(
          reply: isHindi
              ? '₹${amt.toStringAsFixed(2)} को $n रूममेट्स में बराबर बाँटने पर:\n• प्रति व्यक्ति हिस्सा: ₹${per.toStringAsFixed(2)}\n• बाकी $others रूममेट्स आपको ₹${per.toStringAsFixed(2)} प्रति व्यक्ति देंगे (कुल: ₹${recv.toStringAsFixed(2)})।'
              : 'Splitting ₹${amt.toStringAsFixed(2)} among $n roommates:\n• Per-person share: ₹${per.toStringAsFixed(2)}\n• Each of the other $others roommate(s) owes you ₹${per.toStringAsFixed(2)} (total ₹${recv.toStringAsFixed(2)}).',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    // Q20: Percentage split
    if (RegExp(
          r'(?:\b(?:percent|percentage|pratishat)\b|%)',
          caseSensitive: false,
        ).hasMatch(lower) &&
        RegExp(
          r'\b(?:split|divide|bant|baant|calculate|bill|share)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final pcts = RegExp(r'([0-9]+(?:\.[0-9]+)?)\s*%')
          .allMatches(lower)
          .map((m) => double.tryParse(m.group(1)!) ?? 0)
          .toList();
      final amt = _extractRupeeAmount(msg);
      if (pcts.isNotEmpty && amt != null) {
        final sum = pcts.fold<double>(0, (a, b) => a + b);
        if ((sum - 100.0).abs() > 0.5) {
          return AiChatResult(
            reply: 'Percentages sum to ${sum.toStringAsFixed(1)}% instead of 100%.',
            intent: 'answer',
            missingFields: const [],
            provider: 'local',
          );
        }
        final lines = [
          for (var i = 0; i < pcts.length; i++)
            '• Person ${i + 1} (${pcts[i].toStringAsFixed(0)}%): ₹${(amt * pcts[i] / 100).toStringAsFixed(2)}',
        ].join('\n');
        return AiChatResult(
          reply: 'Percentage split of ₹${amt.toStringAsFixed(2)}:\n$lines',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      return AiChatResult(
        reply: isHindi
            ? 'परसेंटेज से स्प्लिट करने के लिए राशि और प्रतिशत लिखें — जैसे: "₹1000 ko 50% 30% 20% mein split karo"।'
            : 'Include amount and percentages — e.g. "Split ₹1000 as 50% 30% 20%".',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    // Q12: Weighted / Double-share / Ratio split
    if (RegExp(
          r'\b(?:double|twice|duguna|2x|triple|ratio)\b',
          caseSensitive: false,
        ).hasMatch(lower) ||
        RegExp(r'\b\d+\s*:\s*\d+\b').hasMatch(lower)) {
      final amt = _extractRupeeAmount(msg) ?? _extractNumbers(msg).firstOrNull;
      final ratioMatch = RegExp(r'\b([0-9]+(?:\s*:\s*[0-9]+)+)\b').firstMatch(lower);
      if (ratioMatch != null && amt != null) {
        final weights = ratioMatch
            .group(1)!
            .split(':')
            .map((x) => double.tryParse(x.trim()) ?? 1.0)
            .toList();
        final totW = weights.fold<double>(0, (a, b) => a + b);
        final lines = [
          for (var i = 0; i < weights.length; i++)
            '• Person ${i + 1}: ₹${(amt * weights[i] / totW).toStringAsFixed(2)}',
        ].join('\n');
        return AiChatResult(
          reply: 'Ratio ${ratioMatch.group(1)} split of ₹${amt.toStringAsFixed(2)}:\n$lines',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      if (amt != null && amt > 0) {
        final pplM = RegExp(
          r'([0-9]+)\s*(?:logon|log|people|persons|roommates|members)',
          caseSensitive: false,
        ).firstMatch(lower);
        final count = pplM != null ? int.parse(pplM.group(1)!) : math.max(2, n);
        final mult = RegExp(r'\b(?:triple|3x|tiguna)\b', caseSensitive: false).hasMatch(lower)
            ? 3.0
            : 2.0;
        final unit = amt / ((count - 1) + mult);
        return AiChatResult(
          reply: isHindi
              ? '₹${amt.toStringAsFixed(2)} को $count लोगों में (1 व्यक्ति ${mult.toStringAsFixed(0)}x शेयर के साथ) स्प्लिट करने पर:\n• विशेष शेयर वाला व्यक्ति: ₹${(unit * mult).toStringAsFixed(2)}\n• बाकी ${count - 1} व्यक्ति: ₹${unit.toStringAsFixed(2)} प्रत्येक'
              : 'Weighted split of ₹${amt.toStringAsFixed(2)} among $count people (1 person at ${mult.toStringAsFixed(0)}x):\n• Weighted person: ₹${(unit * mult).toStringAsFixed(2)}\n• Other ${count - 1} people: ₹${unit.toStringAsFixed(2)} each',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    // Q11 / Q14 / Q15 / Q19: Equal / Exclude-one / Unequal split calculator
    final calcAmt = _extractRupeeAmount(msg);
    final isExpenseCreationCmd =
        _addExpenseHints.hasMatch(lower) ||
        (calcAmt != null &&
            RegExp(r'\bexpense\b', caseSensitive: false).hasMatch(lower));
    if (RegExp(
          r'\b(?:split|divide|bant|baant|share\s+calculate)\b',
          caseSensitive: false,
        ).hasMatch(lower) &&
        !isExpenseCreationCmd &&
        !RegExp(
          r'\b(?:history|rent|electricity|gas|internet|wifi)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      if (RegExp(r'\bunequal\b', caseSensitive: false).hasMatch(lower)) {
        return AiChatResult(
          reply: isHindi
              ? 'असमान स्प्लिट के लिए रेशियो, डबल शेयर या परसेंटेज लिखें — जैसे "₹2000 ko 4 logon mein split karo ek ka double"।'
              : 'Specify a ratio, multiplier, or percentages — e.g. "Split ₹2000 among 4 with one double share" or "Split ₹1500 in 2:1:1".',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final mentioned = _findMentionedUsers(ctx.members, msg);
      final exclOne = RegExp(
        r'\b(?:exclude|excluding|chhor\s*ke|chhod\s*ke|hata\s*ke)\b',
        caseSensitive: false,
      ).hasMatch(lower);
      if (mentioned.isNotEmpty && calcAmt == null && !exclOne) {
        return null;
      }
      if (exclOne && calcAmt == null) {
        return AiChatResult(
          reply: isHindi
              ? 'किसी को हटाकर (${math.max(1, n - 1)} लोगों में) स्प्लिट करने के लिए राशि या नाम लिखें — जैसे "₹600 khana bas Rahul ko chhor ke"।'
              : 'To split excluding someone (among ${math.max(1, n - 1)} members), include the amount or name — e.g. "Dinner ₹600 except Rahul".',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      if (calcAmt == null &&
          ctx.expenses.isNotEmpty &&
          !RegExp(r'\bcalculate\b', caseSensitive: false).hasMatch(lower)) {
        final latest = ctx.expenses.first;
        return AiChatResult(
          reply:
              'Latest expense "${latest.title}" (₹${latest.amount.toStringAsFixed(2)}) divided equally among $n roommates = ₹${(latest.amount / n).toStringAsFixed(2)} per person.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      if (calcAmt != null && calcAmt > 0) {
        final pplM = RegExp(
          r'([0-9]+)\s*(?:logon|log|people|persons|roommates|members)',
          caseSensitive: false,
        ).firstMatch(lower);
        var count = pplM != null ? int.parse(pplM.group(1)!) : n;
        if (exclOne && count > 1 && pplM == null) count -= 1;
        return AiChatResult(
          reply: isHindi
              ? '₹${calcAmt.toStringAsFixed(2)} को $count लोगों में बराबर बाँटने पर प्रति व्यक्ति शेयर: ₹${(calcAmt / math.max(1, count)).toStringAsFixed(2)}।'
              : '₹${calcAmt.toStringAsFixed(2)} split equally among $count people = ₹${(calcAmt / math.max(1, count)).toStringAsFixed(2)} per person.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    return null;
  }

  // ────────────────────────── DIAGNOSTICS & FORECASTS ──────────────────────────

  static AiChatResult? _handleAdvancedDiagnostics({
    required String msg,
    required String lower,
    required bool isHindi,
    required _RoomCtx ctx,
  }) {
    if (RegExp(
      r'\b(?:financial\s+health|health\s+report|health\s+analyze|complete.*report)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return AiChatResult(
        reply: _financialHealthReport(ctx),
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:duplicate|duplicates|dobara|double\s+entry|repeated)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.duplicates.isEmpty) {
        return AiChatResult(
          reply: isHindi
              ? 'कोई डुप्लिकेट ट्रांजैक्शन नहीं मिला!'
              : 'No potential duplicate transactions detected!',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final lines = ctx.duplicates
          .take(6)
          .map(
            (p) =>
                '• "${p.$1.title}" ₹${p.$1.amount.toStringAsFixed(0)} (${DateFormat('yyyy-MM-dd').format(p.$1.expenseDate)}) ↔ "${p.$2.title}" ₹${p.$2.amount.toStringAsFixed(0)}',
          )
          .join('\n');
      return AiChatResult(
        reply: 'Potential duplicate transactions:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:unusual|anomaly|anomalies|outlier|ajeeb|spike|abnormal)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.anomalies.isEmpty) {
        return AiChatResult(
          reply: isHindi
              ? 'कोई असामान्य या अचानक बढ़ा हुआ खर्च नहीं मिला।'
              : 'No unusual spending spikes detected.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final lines = ctx.anomalies
          .take(6)
          .map((a) => '• ${a.$1.title}: ₹${a.$1.amount.toStringAsFixed(0)} (${a.$2})')
          .join('\n');
      return AiChatResult(
        reply: 'Unusual spending detected:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:dispute|disputes|jhagda|unfair|imbalance|conflict)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final issues = <String>[];
      if (ctx.pendingSettlements.isNotEmpty) {
        issues.add('• ${ctx.pendingSettlements.length} settlement(s) awaiting approval.');
      }
      if (ctx.balances != null && ctx.balances!.memberBalances.length >= 2) {
        final totPaid = ctx.balances!.memberBalances
            .fold<double>(0, (s, m) => s + m.totalPaid);
        for (final mb in ctx.balances!.memberBalances) {
          if (totPaid > 0 && (mb.totalPaid / totPaid) > 0.65) {
            issues.add(
              '• Payment imbalance: ${mb.user.fullName} paid ${(mb.totalPaid / totPaid * 100).toStringAsFixed(0)}% of room expenses.',
            );
          }
        }
      }
      if (ctx.duplicates.isNotEmpty) {
        issues.add('• ${ctx.duplicates.length} potential duplicate expense pair(s).');
      }
      return AiChatResult(
        reply: issues.isEmpty
            ? (isHindi
                  ? 'कोई बड़ा वित्तीय विवाद या असंतुलन नहीं मिला!'
                  : 'No financial disputes or major imbalances detected!')
            : 'Potential financial friction points:\n${issues.join('\n')}',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:payment\s+behavio[u]?r|behavio[u]?r\s+analysis|kaun\s+time\s+par)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final list = ctx.balances?.memberBalances ?? const <MemberBalance>[];
      if (list.isEmpty) {
        return const AiChatResult(
          reply: 'No member payment data yet.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final lines = list.map((mb) {
        final cnt = ctx.expenses.where((e) => e.paidById == mb.userId).length;
        final avg = cnt > 0 ? mb.totalPaid / cnt : 0.0;
        return '• ${mb.user.fullName}: $cnt bills paid (avg ₹${avg.toStringAsFixed(0)}), net ${mb.netBalance >= 0 ? '+' : ''}₹${mb.netBalance.toStringAsFixed(0)}';
      }).join('\n');
      return AiChatResult(
        reply: 'Roommate Payment Behavior:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:predict|forecast|expected\s+expenses|agle\s+month.*expect)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final fixed = ctx.recurring.values
          .fold<double>(0, (s, b) => s + b.avgAmount);
      final hist = ctx.months6.take(5).where((m) => m.total > 0).map((m) => m.total).toList();
      final pred = hist.isNotEmpty
          ? math.max(hist.reduce((a, b) => a + b) / hist.length, fixed)
          : fixed + (math.max(0.0, ctx.monthTotal - fixed) / math.max(1, ctx.daysElapsed)) * 30;
      final nextYm = _shiftMonth(ctx.today.year, ctx.today.month, 1);
      final label = DateFormat('MMM yyyy').format(DateTime(nextYm.$1, nextYm.$2));
      return AiChatResult(
        reply:
            'Expected expenses for $label: ~₹${pred.toStringAsFixed(0)} (~₹${(pred / math.max(1, ctx.members.length)).toStringAsFixed(0)}/person).\n• Fixed recurring: ~₹${fixed.toStringAsFixed(0)}',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
          r'\b(?:particular\s+date|specific\s+date|date\s+tak|tak\s+expected|till\s+\d|until\s+\d)\b',
          caseSensitive: false,
        ).hasMatch(lower) ||
        (RegExp(r'\btak\b', caseSensitive: false).hasMatch(lower) &&
            RegExp(r'\bbalance\b', caseSensitive: false).hasMatch(lower))) {
      final targetD = _parseTargetDate(msg, ctx.today);
      if (targetD == null) {
        final curPending = (ctx.balances?.memberBalances ?? const <MemberBalance>[])
            .fold<double>(0, (s, m) => s + math.max(0.0, m.netBalance));
        return AiChatResult(
          reply:
              'Current outstanding balance as of ${DateFormat('yyyy-MM-dd').format(ctx.today)} is ₹${curPending.toStringAsFixed(2)}. Specify a date (e.g. "15 Dec tak balance") for a date-specific calculation.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final paid = <int, double>{for (final m in ctx.members) m.id: 0};
      final share = <int, double>{for (final m in ctx.members) m.id: 0};
      for (final e in ctx.expenses) {
        if (!e.expenseDate.isAfter(targetD)) {
          paid[e.paidById] = (paid[e.paidById] ?? 0) + e.amount;
          for (final s in e.splits) {
            share[s.userId] = (share[s.userId] ?? 0) + s.shareAmount;
          }
        }
      }
      for (final s in ctx.verifiedSettlements) {
        if (!s.settledAt.isAfter(targetD.add(const Duration(days: 1)))) {
          paid[s.payerId] = (paid[s.payerId] ?? 0) + s.amount;
          paid[s.receiverId] = (paid[s.receiverId] ?? 0) - s.amount;
        }
      }
      final lines = ctx.members.map((m) {
        final net = (paid[m.id] ?? 0) - (share[m.id] ?? 0);
        return '• ${m.fullName}: ${net >= 0 ? '+' : ''}₹${net.toStringAsFixed(2)}';
      }).join('\n');
      return AiChatResult(
        reply: 'Balances as of ${DateFormat('yyyy-MM-dd').format(targetD)}:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    return null;
  }

  // ────────────────────────── RECOMMENDATIONS ──────────────────────────

  static AiChatResult? _handleRecommendations({
    required String lower,
    required bool isHindi,
    required _RoomCtx ctx,
  }) {
    final catsM = ctx.catsMonth.isNotEmpty ? ctx.catsMonth : ctx.catsAll;

    if (RegExp(
      r'\b(?:kahan\s+badhi|where.*increase|spending\s+increase|kis.*badh)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.catsLastMonth.isEmpty) {
        return AiChatResult(
          reply: isHindi
              ? 'पिछले महीने का कोई डेटा नहीं है।'
              : 'No expenses recorded last month to compare.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final diffs = <({double d, String cat, double oldV, double newV})>[];
      for (final c in {...catsM.keys, ...ctx.catsLastMonth.keys}) {
        final d = (catsM[c] ?? 0) - (ctx.catsLastMonth[c] ?? 0);
        if (d > 0) {
          diffs.add((d: d, cat: c, oldV: ctx.catsLastMonth[c] ?? 0, newV: catsM[c] ?? 0));
        }
      }
      diffs.sort((a, b) => b.d.compareTo(a.d));
      if (diffs.isEmpty) {
        return AiChatResult(
          reply: isHindi
              ? 'पिछले महीने की तुलना में इस महीने किसी कैटेगरी में खर्च नहीं बढ़ा है!'
              : 'No category increased compared to last month!',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final lines = diffs
          .take(4)
          .map((x) => '• ${x.cat}: ₹${x.oldV.toStringAsFixed(0)} → ₹${x.newV.toStringAsFixed(0)} (+₹${x.d.toStringAsFixed(0)})')
          .join('\n');
      return AiChatResult(
        reply: 'Categories that increased vs last month:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(r'\b(?:afford|affordability)\b', caseSensitive: false).hasMatch(lower)) {
      final pool = ctx.monthExps.isNotEmpty ? ctx.monthExps : ctx.lastMonthExps;
      final fixed = pool
          .where((e) => e.category == 'Rent' || e.category == 'Utilities')
          .fold<double>(0, (s, e) => s + e.amount);
      final tot = ctx.monthTotal > 0 ? ctx.monthTotal : ctx.lastMonthTotal;
      final ratio = tot > 0 ? (fixed / tot * 100) : 0.0;
      return AiChatResult(
        reply:
            'Rent & Utilities: ₹${fixed.toStringAsFixed(0)}/month (₹${(fixed / math.max(1, ctx.members.length)).toStringAsFixed(0)}/person), ${ratio.toStringAsFixed(1)}% of spending.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(r'\bgrocery|groceries\b', caseSensitive: false).hasMatch(lower) &&
        RegExp(r'\b(?:reduce|tips|kam|save|control)\b', caseSensitive: false)
            .hasMatch(lower)) {
      final gTot = (catsM['Groceries'] ?? 0) + (catsM['Vegetables'] ?? 0);
      return AiChatResult(
        reply:
            'Your Groceries + Vegetables spend is ₹${gTot.toStringAsFixed(0)}. Tips:\n1. Batch weekly staples (DMart/BigBasket) instead of frequent small orders.\n2. Buy shared staples in bulk packs.\n3. Cap category spend at ~₹${math.max(1000, ((gTot * 0.85 / 100).round() * 100))}/month.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:unnecessary|faltu|waste|wasteful)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final disc = catsM.entries
          .where((e) => e.key == 'Food & Dining' || e.key == 'Snacks' || e.key == 'Other')
          .toList();
      if (disc.isEmpty) {
        return const AiChatResult(
          reply: 'No major discretionary spending spikes detected.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final lines = disc.map((e) => '• ${e.key}: ₹${e.value.toStringAsFixed(0)}').join('\n');
      return AiChatResult(
        reply: 'Top discretionary spending areas:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:savings\s+possible|sabse\s+zyada\s+savings|save\s+most|most\s+savings)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final disc = catsM.entries
          .where((e) => e.key != 'Rent' && e.key != 'Utilities')
          .toList();
      if (disc.isEmpty) {
        return const AiChatResult(
          reply: 'Most recorded spend is fixed (Rent/Utilities).',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final top = disc.first;
      return AiChatResult(
        reply:
            'Highest savings potential is in ${top.key} (₹${top.value.toStringAsFixed(0)} — a 20% trim saves ~₹${(top.value * 0.2).toStringAsFixed(0)}/month).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:kaise\s+save|save\s+money|how\s+to\s+save|spending\s+control|control\s+kaise)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final budget = ctx.monthlyBudget ?? ctx.suggestedBudget;
      final rem = math.max(0.0, budget - ctx.monthTotal);
      final daysLeft = math.max(1, ctx.daysRemaining);
      return AiChatResult(
        reply:
            'Spending Control Plan:\n• Safe daily cap for remaining $daysLeft day(s): ₹${(rem / daysLeft).toStringAsFixed(0)}/day.\n• Focus on trimming Food & Dining / Snacks by 15–20% and batching grocery orders.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    return null;
  }

  // ────────────────────────── BUDGETS ──────────────────────────

  static AiChatResult? _handleBudgetQueries({
    required String lower,
    required bool isHindi,
    required _RoomCtx ctx,
  }) {
    if (!RegExp(
      r'\b(?:budget|savings|bachat|exceed|cross)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return null;
    }

    final budget = ctx.monthlyBudget;
    final active = budget ?? ctx.suggestedBudget;
    final configured = budget != null && budget > 0;
    final mTot = ctx.monthTotal;

    if (RegExp(r'\bgrocery|groceries\b', caseSensitive: false).hasMatch(lower) &&
        RegExp(
          r'\b(?:suggest|kitna\s+rakhna|should|recommend)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final hist = ctx.months6
          .map((m) => m.categories['Groceries'] ?? 0)
          .where((v) => v > 0)
          .toList();
      final rec = hist.isNotEmpty
          ? ((hist.reduce((a, b) => a + b) / hist.length * 1.05 / 100).round() * 100)
          : math.max(2000, ctx.members.length * 1500);
      return AiChatResult(
        reply:
            'Recommended monthly Groceries budget: ~₹$rec. Say "Set grocery budget ₹$rec" to save it.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:suggest|reasonable|recommend|agle\s+month.*budget|next\s+month.*budget)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return AiChatResult(
        reply:
            'Suggested monthly budget: ₹${ctx.suggestedBudget.toStringAsFixed(0)} (~₹${(ctx.suggestedBudget / math.max(1, ctx.members.length)).toStringAsFixed(0)}/person). Say "Set monthly budget ₹${ctx.suggestedBudget.toStringAsFixed(0)}" to apply it.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:kaunsi\s+category|which\s+category|category.*exceed|exceed.*category)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final exceeded = <String>[];
      ctx.catsMonth.forEach((cat, spent) {
        final cap = ctx.categoryBudgets[cat];
        if (cap != null && spent > cap) {
          exceeded.add('• $cat: ₹${spent.toStringAsFixed(0)} / ₹${cap.toStringAsFixed(0)}');
        }
      });
      if (exceeded.isNotEmpty) {
        return AiChatResult(
          reply: 'Categories exceeding budget:\n${exceeded.join('\n')}',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      return AiChatResult(
        reply: ctx.categoryBudgets.isEmpty
            ? 'No per-category budgets set yet. Say "Set grocery budget ₹4000" to set one.'
            : 'All category budgets are within limits!',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(r'\breport\b', caseSensitive: false).hasMatch(lower)) {
      final pct = active > 0 ? (mTot / active * 100) : 0.0;
      final cats = ctx.catsMonth.entries
          .map((e) => '• ${e.key}: ₹${e.value.toStringAsFixed(0)}')
          .join('\n');
      return AiChatResult(
        reply:
            'Budget Report${configured ? '' : ' (Suggested baseline)'}:\n• Budget: ₹${active.toStringAsFixed(0)}\n• Spent: ₹${mTot.toStringAsFixed(0)} (${pct.toStringAsFixed(1)}%)\n• Remaining: ₹${(active - mTot).toStringAsFixed(0)}\n${cats.isEmpty ? '• No expenses this month' : cats}',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(r'\bsavings\b|\bbachat\b', caseSensitive: false).hasMatch(lower)) {
      if (configured) {
        final diff = budget - mTot;
        return AiChatResult(
          reply: diff >= 0
              ? 'You have saved ₹${diff.toStringAsFixed(0)} within your ₹${budget.toStringAsFixed(0)} budget so far.'
              : 'Spending has exceeded budget by ₹${diff.abs().toStringAsFixed(0)}.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      return AiChatResult(
        reply: ctx.lastMonthTotal > 0
            ? 'Spent ₹${mTot.toStringAsFixed(0)} this month vs ₹${ctx.lastMonthTotal.toStringAsFixed(0)} last month (difference ₹${(ctx.lastMonthTotal - mTot).toStringAsFixed(0)}).'
            : 'Spent ₹${mTot.toStringAsFixed(0)} this month. Set a budget ("Set monthly budget ₹15000") to track savings!',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:percentage|percent|%|kitna\s+use)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final pct = active > 0 ? (mTot / active * 100) : 0.0;
      return AiChatResult(
        reply:
            '${configured ? '' : '(Estimated baseline) '}Used ${pct.toStringAsFixed(1)}% of ₹${active.toStringAsFixed(0)} (₹${mTot.toStringAsFixed(0)} spent).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:cross|over\s*budget|exceeded|paar)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (!configured) {
        return AiChatResult(
          reply:
              'No monthly budget is set yet (this month spent ₹${mTot.toStringAsFixed(0)}). Say "Set monthly budget ₹15000".',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      return AiChatResult(
        reply: mTot > budget
            ? 'Yes, over budget by ₹${(mTot - budget).toStringAsFixed(0)} (₹${mTot.toStringAsFixed(0)} / ₹${budget.toStringAsFixed(0)}).'
            : 'No, within budget with ₹${(budget - mTot).toStringAsFixed(0)} remaining.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:remaining|bacha|baki|baaki|left)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final rem = active - mTot;
      return AiChatResult(
        reply:
            '${configured ? '' : '(Suggested baseline) '}Remaining budget: ₹${rem.toStringAsFixed(0)}.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    return AiChatResult(
      reply: configured
          ? 'This month\'s budget is ₹${budget.toStringAsFixed(0)} (spent ₹${mTot.toStringAsFixed(0)}, remaining ₹${(budget - mTot).toStringAsFixed(0)}).'
          : 'No monthly budget is set yet. Recommended: ₹${ctx.suggestedBudget.toStringAsFixed(0)} — say "Set monthly budget ₹${ctx.suggestedBudget.toStringAsFixed(0)}" to save it.',
      intent: 'answer',
      missingFields: const [],
      provider: 'local',
    );
  }

  // ────────────────────────── BILLS & UTILITIES ──────────────────────────

  static AiChatResult? _handleBillQueries({
    required String msg,
    required String lower,
    required bool isHindi,
    required _RoomCtx ctx,
  }) {
    final n = math.max(1, ctx.members.length);

    if (RegExp(
      r'\b(?:kaun\s+pay\s+karega|who\s+should\s+pay|kisne\s+pay\s+karna)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final list = ctx.balances?.memberBalances ?? const <MemberBalance>[];
      if (list.isEmpty) {
        return const AiChatResult(
          reply: 'No member balance data available yet.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final best = ([...list]..sort((a, b) => a.netBalance.compareTo(b.netBalance))).first;
      return AiChatResult(
        reply:
            '${best.user.fullName} should pay next — they currently have the lowest net balance (${best.netBalance.toStringAsFixed(0)}).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
          r'\b(?:3\s*months?|three\s+months?|pichhle\s+3)\b',
          caseSensitive: false,
        ).hasMatch(lower) &&
        RegExp(
          r'\b(?:compare|bill|electricity|bijli|wifi|internet|rent|gas|utilities)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final topic = _detectTopic(lower) ?? 'electricity';
      final lines = <String>[];
      for (var offset = -2; offset <= 0; offset++) {
        final ym = _shiftMonth(ctx.today.year, ctx.today.month, offset);
        final hits = ctx.expenses
            .where(
              (e) =>
                  e.expenseDate.year == ym.$1 &&
                  e.expenseDate.month == ym.$2 &&
                  _matchesTopic(e, topic),
            )
            .toList();
        final tot = hits.fold<double>(0, (s, e) => s + e.amount);
        final label = DateFormat('MMM yyyy').format(DateTime(ym.$1, ym.$2));
        lines.add('• $label: ₹${tot.toStringAsFixed(0)} (${hits.length} bill(s))');
      }
      return AiChatResult(
        reply: 'Last 3 months ${_billTopics[topic]?.$1 ?? 'Utility'} comparison:\n${lines.join('\n')}',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:pending\s+bills|bills.*pending|kaunse\s+bills|unpaid\s+bills)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final lines = <String>[];
      for (final b in ctx.recurring.values.where((b) => !b.paidThisMonth)) {
        lines.add(
          '• ${b.label}: not logged this month yet (last ₹${b.latest.amount.toStringAsFixed(0)})',
        );
      }
      for (final s in ctx.pendingSettlements.take(5)) {
        lines.add(
          '• Unverified settlement: ${s.payer.fullName} → ${s.receiver.fullName} ₹${s.amount.toStringAsFixed(0)}',
        );
      }
      return AiChatResult(
        reply: lines.isEmpty
            ? 'All recurring bills are logged this month and no settlements are pending!'
            : 'Pending bills & approvals:\n${lines.join('\n')}',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:due\s+date|kab\s+due|next\s+bill)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.recurring.isEmpty) {
        return const AiChatResult(
          reply: 'No recurring bills (Rent, Electricity, WiFi) recorded yet.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final sorted = ctx.recurring.values.toList()
        ..sort((a, b) => a.nextDueDate.compareTo(b.nextDueDate));
      final lines = sorted
          .map(
            (b) =>
                '• ${b.label}: ~${DateFormat('yyyy-MM-dd').format(b.nextDueDate)} (est. ₹${b.avgAmount.toStringAsFixed(0)})',
          )
          .join('\n');
      return AiChatResult(
        reply: 'Estimated upcoming bill due dates:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(r'\b(?:utility|utilities)\b', caseSensitive: false)
            .hasMatch(lower) &&
        RegExp(
          r'\b(?:total|kitne|kitna|this\s+month|is\s+month)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final uExps = ctx.monthExps.where((e) => e.category == 'Utilities').toList();
      final tot = uExps.fold<double>(0, (s, e) => s + e.amount);
      return AiChatResult(
        reply:
            'This month\'s utility expenses: ₹${tot.toStringAsFixed(2)} across ${uExps.length} bill(s).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    final topic = _detectTopic(lower);
    if (topic != null &&
        RegExp(
          r'\b(?:last\s+month|pichhle\s+mahine|kitna\s+tha)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final lm = ctx.recurring[topic]?.lastMonth ?? const <Expense>[];
      final label = _billTopics[topic]!.$1;
      if (lm.isEmpty) {
        return AiChatResult(
          reply: 'No $label bill recorded last month.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final tot = lm.fold<double>(0, (s, e) => s + e.amount);
      return AiChatResult(
        reply: 'Last month\'s $label total: ₹${tot.toStringAsFixed(2)} (${lm.length} bill(s)).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (topic != null &&
        RegExp(
          r'\b(?:split|divide|contribution|share|bant|baant|calculate)\b',
          caseSensitive: false,
        ).hasMatch(lower) &&
        !RegExp(
          r'\b(?:add|record|save|log|expense|pay\s+kiya|paid\s+by)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final label = _billTopics[topic]!.$1;
      var amt = _extractRupeeAmount(msg) ?? _extractNumbers(msg).firstOrNull;
      amt ??= ctx.recurring[topic]?.latest.amount;
      if (amt == null) {
        return AiChatResult(
          reply: 'Include the $label bill amount (e.g. "$label ₹1200") to calculate each roommate\'s share.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      return AiChatResult(
        reply:
            'Splitting ₹${amt.toStringAsFixed(2)} $label bill among $n roommates = ₹${(amt / n).toStringAsFixed(2)} per person.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    return null;
  }

  // ────────────────────────── ANALYTICS & REPORTS ──────────────────────────

  static AiChatResult? _handleAnalyticsQueries({
    required String lower,
    required bool isHindi,
    required _RoomCtx ctx,
  }) {
    if (RegExp(r'\bcompare\b', caseSensitive: false).hasMatch(lower) &&
        RegExp(
          r'\blast\s+month|pichhle\s+mahine\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final diff = ctx.monthTotal - ctx.lastMonthTotal;
      final pct = ctx.lastMonthTotal > 0
          ? ' (${(diff / ctx.lastMonthTotal * 100).toStringAsFixed(1)}%)'
          : '';
      return AiChatResult(
        reply:
            'Month Comparison:\n• Last month: ₹${ctx.lastMonthTotal.toStringAsFixed(2)} (${ctx.lastMonthExps.length} txns)\n• This month: ₹${ctx.monthTotal.toStringAsFixed(2)} (${ctx.monthExps.length} txns)\n• Difference: ${diff >= 0 ? '+' : ''}₹${diff.toStringAsFixed(2)}$pct',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:graph|chart|bar\s+chart|visual)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final maxV = ctx.months6.fold<double>(0, (m, x) => math.max(m, x.total));
      final bars = ctx.months6.map((m) {
        final fill = maxV > 0 ? ((m.total / maxV) * 10).round() : 0;
        final bar = '${'█' * fill}${'░' * (10 - fill)}';
        return '${m.label.padRight(9)} $bar ₹${m.total.toStringAsFixed(0)}';
      }).join('\n');
      return AiChatResult(
        reply: '### Monthly Expense Graph (Last 6 Months)\n```\n$bars\n```',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:6\s*months?|six\s+months?|chhah\s+mahine|6\s*mahine)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final tot6 = ctx.months6.fold<double>(0, (s, m) => s + m.total);
      final rows = ctx.months6
          .map(
            (m) =>
                '| ${m.label} | ₹${m.total.toStringAsFixed(0)} | ${m.count} | ${m.topCategory ?? '-'} |',
          )
          .join('\n');
      return AiChatResult(
        reply:
            '### 6-Month Financial Report\n> **Total:** ₹${tot6.toStringAsFixed(0)} | **Monthly Avg:** ₹${(tot6 / 6).toStringAsFixed(0)}\n\n| Month | Total | Txns | Top Category |\n| --- | ---: | ---: | --- |\n$rows',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\btrend\b|\bincrease\s+ho\s+raha|\bdecrease\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.lastMonthTotal == 0 && ctx.monthTotal == 0) {
        return const AiChatResult(
          reply: 'Not enough expense history to determine a trend yet.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final prevDays = DateTime(ctx.lastYm.$1, ctx.lastYm.$2 + 1, 0).day;
      final curPace = ctx.monthTotal / math.max(1, ctx.daysElapsed);
      final prevPace = ctx.lastMonthTotal / math.max(1, prevDays);
      final pct = prevPace > 0 ? ((curPace - prevPace) / prevPace * 100) : 100.0;
      final dir = pct > 5 ? 'increasing 📈' : (pct < -5 ? 'decreasing 📉' : 'stable ➡️');
      return AiChatResult(
        reply:
            'Spending trend is $dir (${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}% daily pace: ₹${prevPace.toStringAsFixed(0)}/day → ₹${curPace.toStringAsFixed(0)}/day).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(r'\btop\s*5\b|\b5\s+expensive\b', caseSensitive: false)
        .hasMatch(lower)) {
      if (ctx.expenses.isEmpty) {
        return const AiChatResult(
          reply: 'No expenses recorded yet.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final top5 = ([...ctx.expenses]..sort((a, b) => b.amount.compareTo(a.amount)))
          .take(5)
          .toList();
      final lines = [
        for (var i = 0; i < top5.length; i++)
          '${i + 1}. ${top5[i].title}: ₹${top5[i].amount.toStringAsFixed(0)} (${top5[i].category}, ${DateFormat('dd MMM').format(top5[i].expenseDate)})',
      ].join('\n');
      return AiChatResult(
        reply: 'Top 5 most expensive transactions:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\bdaily\s+average\b|\baverage\s+daily\b|\bper\s+day\b|\brozana\s+average\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final mAvg = ctx.monthTotal / math.max(1, ctx.daysElapsed);
      final wAvg = ctx.weekTotal / 7.0;
      final n = math.max(1, ctx.members.length);
      return AiChatResult(
        reply:
            'Daily Average Spending:\n• This month: ₹${mAvg.toStringAsFixed(2)}/day (₹${(mAvg / n).toStringAsFixed(2)}/person)\n• Last 7 days: ₹${wAvg.toStringAsFixed(2)}/day',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:week|weekly|hafta|hafte|7\s*days)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.weekExps.isEmpty) {
        return AiChatResult(
          reply: isHindi
              ? 'इस सप्ताह अभी तक कोई खर्च दर्ज नहीं हुआ है।'
              : 'No expenses recorded in the last 7 days.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final lines = ctx.weekExps
          .take(8)
          .map(
            (e) =>
                '• ${e.title}: ₹${e.amount.toStringAsFixed(0)} (${e.category}, ${DateFormat('dd MMM').format(e.expenseDate)})',
          )
          .join('\n');
      return AiChatResult(
        reply:
            'Last 7 days total: ₹${ctx.weekTotal.toStringAsFixed(2)} across ${ctx.weekExps.length} expense(s):\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:kis\s+category|which\s+category|category[- ]?wise|category\s+breakdown|categories)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.catsAll.isEmpty) {
        return const AiChatResult(
          reply: 'No categorized expenses recorded yet.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final tot = ctx.catsAll.values.fold<double>(0, (a, b) => a + b);
      final top = ctx.catsAll.entries.first;
      final lines = ctx.catsAll.entries
          .map((e) => '• ${e.key}: ₹${e.value.toStringAsFixed(0)} (${(e.value / tot * 100).toStringAsFixed(1)}%)')
          .join('\n');
      return AiChatResult(
        reply: 'Highest category: ${top.key} (₹${top.value.toStringAsFixed(0)}).\nBreakdown:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:financial\s+activity|activity\s+summarize|group.*summarize)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return AiChatResult(
        reply: _financialHealthReport(ctx),
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    return null;
  }

  // ────────────────────────── BALANCES & SETTLEMENTS ──────────────────────────

  static AiChatResult? _handleBalanceAndSettlementQueries({
    required String msg,
    required String lower,
    required bool isHindi,
    required _RoomCtx ctx,
  }) {
    final balances = ctx.balances;

    if (RegExp(
      r'\b(?:payment\s+history|settlement\s+history|settled\s+history)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.settlements.isEmpty) {
        return const AiChatResult(
          reply: 'No settlement payments recorded yet.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final lines = ctx.settlements
          .take(6)
          .map(
            (s) =>
                '• ${s.payer.fullName} → ${s.receiver.fullName}: ₹${s.amount.toStringAsFixed(2)} (${s.isVerified ? 'Verified' : 'Pending'})',
          )
          .join('\n');
      return AiChatResult(
        reply:
            'Payment History (${ctx.verifiedSettlements.length} verified, ${ctx.pendingSettlements.length} pending):\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (balances == null) {
      if (RegExp(
        r'\b(owe|owes|balance|balances|settle|settlement|hisab|udhar|dena|lena)\b',
        caseSensitive: false,
      ).hasMatch(lower)) {
        return AiChatResult(
          reply: isHindi
              ? 'इस रूम का बैलेंस डेटा अभी लोड नहीं हुआ है। कृपया रिफ्रेश करें।'
              : 'Balances for this room are not loaded yet. Pull to refresh.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      return null;
    }

    if (RegExp(
      r'\b(?:ek\s+hi\s+payment|single\s+payment|one\s+payment)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final myOut = balances.suggestedSettlements
          .where((s) => s.fromUser.id == ctx.currentUserId)
          .toList();
      if (myOut.isEmpty) {
        return const AiChatResult(
          reply: 'You don\'t owe anyone right now!',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      if (myOut.length == 1) {
        final s = myOut.first;
        return AiChatResult(
          reply:
              'Yes! 1 payment of ₹${s.amount.toStringAsFixed(2)} to ${s.toUser.fullName} clears all your dues.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final list = myOut
          .map((s) => '${s.toUser.fullName} (₹${s.amount.toStringAsFixed(2)})')
          .join(', ');
      return AiChatResult(
        reply: 'Your dues go to ${myOut.length} people: $list.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:settlement\s+ke\s+baad|after\s+settlement)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final lines = balances.memberBalances
          .map((m) => '• ${m.user.fullName}: ${m.netBalance.toStringAsFixed(2)} → ₹0.00')
          .join('\n');
      return AiChatResult(
        reply: 'After completing suggested settlements, all balances become ₹0.00:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:sabse\s+pehle\s+payment|pay\s+first|who\s+should\s+pay\s+first)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (balances.suggestedSettlements.isEmpty) {
        return const AiChatResult(
          reply: 'Everyone is already settled!',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final debtor = ([...balances.memberBalances]
            ..sort((a, b) => a.netBalance.compareTo(b.netBalance)))
          .first;
      return AiChatResult(
        reply:
            '${debtor.user.fullName} should pay first (largest negative balance: owes ₹${debtor.netBalance.abs().toStringAsFixed(2)}).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:minimum\s+transactions|settlement\s+plan|balance\s+zero|hisaab\s+clear)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final txns = balances.suggestedSettlements;
      if (txns.isEmpty) {
        return const AiChatResult(
          reply: 'All balances are already settled — 0 transactions needed!',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final lines = [
        for (var i = 0; i < txns.length; i++)
          '${i + 1}. ${txns[i].fromUser.fullName} → ${txns[i].toUser.fullName}: ₹${txns[i].amount.toStringAsFixed(2)}',
      ].join('\n');
      return AiChatResult(
        reply: 'Minimum ${txns.length} transaction(s) needed to settle everyone to ₹0:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:receive\s+karne|mujhe.*milne|kaun.*mere\s+paise\s+dene|who\s+owes\s+me)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final incoming = balances.suggestedSettlements
          .where((s) => s.toUser.id == ctx.currentUserId)
          .toList();
      if (incoming.isEmpty) {
        return const AiChatResult(
          reply: 'Nobody owes you money right now.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final tot = incoming.fold<double>(0, (s, x) => s + x.amount);
      final lines = incoming
          .map((s) => '• ${s.fromUser.fullName}: ₹${s.amount.toStringAsFixed(2)}')
          .join('\n');
      return AiChatResult(
        reply: 'You are owed ₹${tot.toStringAsFixed(2)}:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:mere\s+upar.*pending|main\s+kisko|kisko\s+kitne\s+paise\s+den\w*|kisko\s+payment\s+karni|who\s+do\s+i\s+owe|should\s+i\s+pay)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final out = balances.suggestedSettlements
          .where((s) => s.fromUser.id == ctx.currentUserId)
          .toList();
      if (out.isEmpty) {
        return AiChatResult(
          reply: isHindi ? 'आपके ऊपर कोई बकाया नहीं है!' : 'You don\'t owe anyone anything right now!',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final tot = out.fold<double>(0, (s, x) => s + x.amount);
      final lines = out
          .map((s) => '• ${s.toUser.fullName}: ₹${s.amount.toStringAsFixed(2)}')
          .join('\n');
      return AiChatResult(
        reply: 'You owe ₹${tot.toStringAsFixed(2)}:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(r'\bnegative\b', caseSensitive: false).hasMatch(lower)) {
      final negs = balances.memberBalances.where((m) => m.netBalance < -0.01).toList();
      if (negs.isEmpty) {
        return const AiChatResult(
          reply: 'No roommate has a negative balance!',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final lines = negs
          .map((m) => '• ${m.user.fullName}: -₹${m.netBalance.abs().toStringAsFixed(2)}')
          .join('\n');
      return AiChatResult(
        reply: 'Roommates with negative balances:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:zyada\s+pay|jyada\s+pay|overpaid|overpay)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final pos = balances.memberBalances.where((m) => m.netBalance > 0.01).toList();
      if (pos.isEmpty) {
        return const AiChatResult(
          reply: 'Nobody has overpaid their share right now.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final lines = pos
          .map((m) => '• ${m.user.fullName}: paid ₹${m.totalPaid.toStringAsFixed(0)} vs share ₹${m.totalShare.toStringAsFixed(0)} (+₹${m.netBalance.toStringAsFixed(2)})')
          .join('\n');
      return AiChatResult(
        reply: 'Roommates who paid more than their share:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:sabse\s+zyada\s+outstanding|highest\s+outstanding|largest\s+balance|biggest\s+balance)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (balances.memberBalances.isEmpty) {
        return const AiChatResult(
          reply: 'No balances available.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final top = ([...balances.memberBalances]
            ..sort((a, b) => b.netBalance.abs().compareTo(a.netBalance.abs())))
          .first;
      return AiChatResult(
        reply:
            '${top.user.fullName} has the largest outstanding balance (${top.netBalance >= 0 ? 'is owed' : 'owes'} ₹${top.netBalance.abs().toStringAsFixed(2)}).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:group\s+mein\s+total\s+pending|total\s+pending\s+amount)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final pending = balances.memberBalances
          .fold<double>(0, (s, m) => s + math.max(0.0, m.netBalance));
      return AiChatResult(
        reply: 'Total pending unsettled amount in the group: ₹${pending.toStringAsFixed(2)}.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:sabhi\s+roommates.*balance|balances\s+compare|compare.*balances|all.*balances|pending\s+payments)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (RegExp(r'\bpending\s+payments\b', caseSensitive: false).hasMatch(lower)) {
        final lines = balances.suggestedSettlements
            .map((s) => '• ${s.fromUser.fullName} → ${s.toUser.fullName}: ₹${s.amount.toStringAsFixed(2)}')
            .join('\n');
        return AiChatResult(
          reply: lines.isEmpty ? 'No pending payments!' : lines,
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final ranked = [...balances.memberBalances]
        ..sort((a, b) => b.netBalance.compareTo(a.netBalance));
      final lines = ranked
          .map(
            (m) =>
                '• ${m.user.fullName}: paid ₹${m.totalPaid.toStringAsFixed(0)} | share ₹${m.totalShare.toStringAsFixed(0)} | net ${m.netBalance >= 0 ? '+' : ''}₹${m.netBalance.toStringAsFixed(2)}',
          )
          .join('\n');
      return AiChatResult(
        reply: 'All Roommate Balances:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    final mentioned = _findMentionedUsers(ctx.members, msg);
    if (mentioned.isNotEmpty &&
        RegExp(r'\b(?:share|balance|hisab|paid|kitna|upi)\b', caseSensitive: false)
            .hasMatch(lower)) {
      final lines = <String>[];
      for (final u in mentioned) {
        final mb = balances.memberBalances.where((m) => m.userId == u.id).firstOrNull;
        if (mb != null) {
          lines.add(
            '• ${mb.user.fullName}: share ₹${mb.totalShare.toStringAsFixed(2)}, paid ₹${mb.totalPaid.toStringAsFixed(2)}, net ${mb.netBalance >= 0 ? '+' : ''}₹${mb.netBalance.toStringAsFixed(2)}',
          );
        }
      }
      if (lines.isNotEmpty) {
        return AiChatResult(
          reply: lines.join('\n'),
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    // General "who owes whom" / "balance"
    if (RegExp(
      r'\b(owe|owes|balance|balances|settle|settlement|hisab|udhar|dena|lena)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (balances.suggestedSettlements.isEmpty) {
        return AiChatResult(
          reply: isHindi
              ? 'सब हिसाब बराबर है! इस रूम में किसी का कोई बकाया नहीं है।'
              : 'All settled up! Nobody owes anything in ${ctx.room?.name ?? 'this room'}.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final lines = balances.suggestedSettlements
          .map(
            (s) =>
                '• ${s.fromUser.fullName} → ${s.toUser.fullName}: ₹${s.amount.toStringAsFixed(2)}',
          )
          .join('\n');
      var myLine = '';
      if (ctx.currentUserId != null) {
        final mine = balances.memberBalances
            .where((m) => m.userId == ctx.currentUserId)
            .firstOrNull;
        if (mine != null) {
          if (mine.netBalance > 0.01) {
            myLine = '\n\nYou are owed ₹${mine.netBalance.toStringAsFixed(2)} overall.';
          } else if (mine.netBalance < -0.01) {
            myLine = '\n\nYou owe ₹${mine.netBalance.abs().toStringAsFixed(2)} overall.';
          } else {
            myLine = '\n\nYour net balance is ₹0.00.';
          }
        }
      }
      return AiChatResult(
        reply: '${isHindi ? 'हिसाब विवरण:' : 'Who owes whom:'}\n$lines$myLine',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    return null;
  }

  // ────────────────────────── EXPENSE QUERIES ──────────────────────────

  static AiChatResult? _handleExpenseQueries({
    required String msg,
    required String lower,
    required bool isHindi,
    required _RoomCtx ctx,
  }) {
    if (RegExp(r'\bsplit\s+history\b', caseSensitive: false).hasMatch(lower)) {
      if (ctx.expenses.isEmpty) {
        return const AiChatResult(
          reply: 'No expenses recorded yet.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final target = ctx.expenses
              .where((e) => lower.contains(e.title.toLowerCase()))
              .firstOrNull ??
          ctx.expenses.first;
      final splitLines = target.splits
          .map((s) => '  - ${s.user.fullName}: ₹${s.shareAmount.toStringAsFixed(2)}')
          .join('\n');
      return AiChatResult(
        reply:
            'Split details for "${target.title}" (₹${target.amount.toStringAsFixed(2)}, paid by ${target.paidBy.fullName}):\n${splitLines.isEmpty ? '  (No split rows)' : splitLines}',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(r'\b(?:yesterday|kal|parso)\b', caseSensitive: false)
            .hasMatch(lower) &&
        !RegExp(
          r'\b(?:kal\s+raat.*mangwaya|add|record)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final exps = lower.contains('parso')
          ? ctx.expenses.where((e) {
              final d = ctx.today.subtract(const Duration(days: 2));
              return e.expenseDate.year == d.year &&
                  e.expenseDate.month == d.month &&
                  e.expenseDate.day == d.day;
            }).toList()
          : ctx.yesterdayExps;
      if (exps.isEmpty) {
        return AiChatResult(
          reply: isHindi ? 'कल कोई खर्च दर्ज नहीं हुआ था।' : 'No expenses recorded for that day.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final tot = exps.fold<double>(0, (s, e) => s + e.amount);
      final lines = exps
          .take(8)
          .map((e) => '• ${e.title}: ₹${e.amount.toStringAsFixed(0)} (${e.category})')
          .join('\n');
      return AiChatResult(
        reply: 'Total: ₹${tot.toStringAsFixed(2)}:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:last\s+month|pichhle\s+mahine|previous\s+month)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.lastMonthExps.isEmpty) {
        return const AiChatResult(
          reply: 'No expenses recorded last month.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final lines = ctx.lastMonthExps
          .take(8)
          .map((e) => '• ${e.title}: ₹${e.amount.toStringAsFixed(0)} (${DateFormat('dd MMM').format(e.expenseDate)})')
          .join('\n');
      return AiChatResult(
        reply: 'Last month total: ₹${ctx.lastMonthTotal.toStringAsFixed(2)} (${ctx.lastMonthExps.length} txns):\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:last\s*5|recent\s*5|mere\s+last|my\s+last)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final mine = ctx.expenses
          .where(
            (e) =>
                e.paidById == ctx.currentUserId ||
                e.splits.any((s) => s.userId == ctx.currentUserId),
          )
          .take(5)
          .toList();
      if (mine.isEmpty) {
        return const AiChatResult(
          reply: 'No transactions involving you yet.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final lines = mine
          .map(
            (e) =>
                '• ${e.title}: ₹${e.amount.toStringAsFixed(0)} (${DateFormat('dd MMM').format(e.expenseDate)})',
          )
          .join('\n');
      return AiChatResult(
        reply: 'Your last 5 transactions:\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:personal\s+expenses|mere\s+personal)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final personal = ctx.expenses
          .where((e) => e.splits.length == 1 && e.splits.first.userId == ctx.currentUserId)
          .toList();
      final tot = personal.fold<double>(0, (s, e) => s + e.amount);
      return AiChatResult(
        reply:
            'Your personal-only expenses: ${personal.length} txn(s), ₹${tot.toStringAsFixed(2)}.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(?:mere\s+expenses\s+ka\s+summary|my\s+expense\s+summary|summarize\s+my\s+expenses)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final mb = ctx.balances?.memberBalances
          .where((m) => m.userId == ctx.currentUserId)
          .firstOrNull;
      if (mb != null) {
        return AiChatResult(
          reply:
              'Your Expense Summary:\n• Paid: ₹${mb.totalPaid.toStringAsFixed(2)} | Share: ₹${mb.totalShare.toStringAsFixed(2)} | Net: ${mb.netBalance >= 0 ? '+' : ''}₹${mb.netBalance.toStringAsFixed(2)}',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    // Category lookup (only if not an expense logging command)
    final isExpenseLog =
        _addExpenseHints.hasMatch(lower) ||
        (RegExp(r'\bexpense\b', caseSensitive: false).hasMatch(lower) &&
            _extractRupeeAmount(msg) != null);
    if (!isExpenseLog) {
      final cat = _detectCategory(lower);
      final isThisMonth = RegExp(
        r'\b(?:is\s+month|this\s+month|iss\s+mahine|mahine)\b',
        caseSensitive: false,
      ).hasMatch(lower);
      if (cat != null &&
          !RegExp(
            r'\b(?:all|total\s+expense|summary|compare)\b',
            caseSensitive: false,
          ).hasMatch(lower)) {
        final pool = isThisMonth ? ctx.monthExps : ctx.expenses;
        final hits = pool.where((e) => e.category == cat).toList();
        final tot = hits.fold<double>(0, (s, e) => s + e.amount);
        return AiChatResult(
          reply:
              '$cat spending (${isThisMonth ? 'this month' : 'all time'}): ₹${tot.toStringAsFixed(2)} across ${hits.length} expense(s).',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    if (RegExp(
      r'\b(?:kis\s+roommate\s+ne\s+sabse\s+zyada|who\s+spent\s+the\s+most|top\s+spender)\b',
      caseSensitive: false,
    ).hasMatch(lower) &&
        ctx.balances != null &&
        ctx.balances!.memberBalances.isNotEmpty) {
      final ranked = [...ctx.balances!.memberBalances]
        ..sort((a, b) => b.totalPaid.compareTo(a.totalPaid));
      final top = ranked.first;
      return AiChatResult(
        reply:
            'Top spender: ${top.user.fullName} (₹${top.totalPaid.toStringAsFixed(2)} paid).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(sabse\s+jyada|sabse\s+zyada|sabse\s+bada|sabse\s+expensive|most\s+expensive|highest|biggest|largest|max)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.expenses.isEmpty) {
        return const AiChatResult(
          reply: 'No expenses recorded in this room yet.',
          intent: 'answer',
          missingFields: [],
          provider: 'local',
        );
      }
      final biggest = ([...ctx.expenses]
            ..sort((a, b) => b.amount.compareTo(a.amount)))
          .first;
      return AiChatResult(
        reply: isHindi
            ? 'सबसे बड़ा खर्च: ${biggest.title} (₹${biggest.amount.toStringAsFixed(0)}, ${DateFormat('dd MMM').format(biggest.expenseDate)})।'
            : 'Most expensive transaction: ${biggest.title} (₹${biggest.amount.toStringAsFixed(0)} on ${DateFormat('dd MMM').format(biggest.expenseDate)}).',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(
      r'\b(recent|last|latest|list|expenses|history|kharida)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      if (ctx.expenses.isEmpty) {
        return AiChatResult(
          reply: isHindi
              ? 'इस रूम में अभी कोई खर्च दर्ज नहीं है।'
              : 'No expenses recorded in ${ctx.room?.name ?? 'this room'} yet.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final lines = ctx.expenses.take(5).map((e) {
        final dateStr = DateFormat('dd MMM').format(e.expenseDate);
        return '• ${e.title}: ₹${e.amount.toStringAsFixed(0)} (${e.category}, $dateStr) — ${e.paidBy.fullName}';
      }).join('\n');
      return AiChatResult(
        reply: '${isHindi ? 'हाल के खर्च:' : 'Recent expenses:'}\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (RegExp(r'\b(today|aaj)\b|आज', caseSensitive: false).hasMatch(lower) &&
        !_addExpenseHints.hasMatch(lower)) {
      if (ctx.todayExps.isEmpty) {
        return AiChatResult(
          reply: isHindi
              ? 'आज अभी तक कोई खर्च दर्ज नहीं हुआ है।'
              : 'No expenses recorded today yet.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
      final lines = ctx.todayExps
          .map((e) => '• ${e.title}: ₹${e.amount.toStringAsFixed(0)} (${e.category})')
          .join('\n');
      return AiChatResult(
        reply: isHindi
            ? 'आज ${ctx.todayExps.length} खर्च हुए हैं, कुल ₹${ctx.todayTotal.toStringAsFixed(0)}:\n$lines'
            : 'Today\'s spending is ₹${ctx.todayTotal.toStringAsFixed(2)} across ${ctx.todayExps.length} expense(s):\n$lines',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (ctx.balances != null &&
        ctx.currentUserId != null &&
        RegExp(
          r'\b(mera|meri|mere|maine|my\s+spend|my\s+share|how\s+much\s+did\s+i)\b',
          caseSensitive: false,
        ).hasMatch(lower) &&
        !RegExp(
          r'\b(group|room|sabhi|all)\b',
          caseSensitive: false,
        ).hasMatch(lower)) {
      final mine = ctx.balances!.memberBalances
          .where((m) => m.userId == ctx.currentUserId)
          .firstOrNull;
      if (mine != null) {
        final statusText = mine.netBalance >= 0
            ? (isHindi
                  ? 'आपको ₹${mine.netBalance.toStringAsFixed(2)} मिलने हैं'
                  : 'you are owed ₹${mine.netBalance.toStringAsFixed(2)}')
            : (isHindi
                  ? 'आपको ₹${mine.netBalance.abs().toStringAsFixed(2)} देने हैं'
                  : 'you owe ₹${mine.netBalance.abs().toStringAsFixed(2)}');
        return AiChatResult(
          reply: isHindi
              ? 'आपने ₹${mine.totalPaid.toStringAsFixed(2)} दिए हैं, आपका शेयर ₹${mine.totalShare.toStringAsFixed(2)} है, और $statusText।'
              : 'You\'ve paid ₹${mine.totalPaid.toStringAsFixed(2)}, your share is ₹${mine.totalShare.toStringAsFixed(2)}, so $statusText.',
          intent: 'answer',
          missingFields: const [],
          provider: 'local',
        );
      }
    }

    if (RegExp(
      r'\b(month|mahina|category|categories|breakdown|total|spent|spend|summary|kitna|kharch|kharcha|aaj\s+tak)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      final totalAll = ctx.expenses.fold<double>(0, (s, e) => s + e.amount);
      final topCats = ctx.catsAll.entries
          .take(4)
          .map((e) => '${e.key}: ₹${e.value.toStringAsFixed(0)}')
          .join(', ');
      return AiChatResult(
        reply: isHindi
            ? 'कुल खर्च: ₹${totalAll.toStringAsFixed(0)} (${ctx.expenses.length} खर्च)।\nइस महीने: ₹${ctx.monthTotal.toStringAsFixed(0)} (${ctx.monthExps.length} खर्च)।\nमुख्य श्रेणियाँ: ${topCats.isEmpty ? 'कोई नहीं' : topCats}।'
            : 'Room total: ₹${totalAll.toStringAsFixed(2)} (${ctx.expenses.length} expenses).\nThis month (${DateFormat('MMM yyyy').format(ctx.today)}): ₹${ctx.monthTotal.toStringAsFixed(2)} (${ctx.monthExps.length} expenses).\nTop categories: ${topCats.isEmpty ? 'none' : topCats}.',
        intent: 'answer',
        missingFields: const [],
        provider: 'local',
      );
    }

    if (ctx.balances != null && !isExpenseLog) {
      for (final mb in ctx.balances!.memberBalances) {
        final first = mb.user.fullName.trim().split(' ').first.toLowerCase();
        if (first.length >= 2 &&
            (RegExp('\\b${RegExp.escape(first)}\\b').hasMatch(lower) ||
                lower.contains(mb.user.username.toLowerCase()))) {
          final status = mb.netBalance >= 0
              ? 'is owed ₹${mb.netBalance.toStringAsFixed(2)}'
              : 'owes ₹${mb.netBalance.abs().toStringAsFixed(2)}';
          return AiChatResult(
            reply:
                '${mb.user.fullName} paid ₹${mb.totalPaid.toStringAsFixed(2)} (share ₹${mb.totalShare.toStringAsFixed(2)}) and $status.',
            intent: 'answer',
            missingFields: const [],
            provider: 'local',
          );
        }
      }
    }

    return null;
  }

  // ────────────────────────── HELPERS ──────────────────────────

  static String _financialHealthReport(_RoomCtx ctx) {
    final totalAll = ctx.balances?.totalRoomExpenses ??
        ctx.expenses.fold<double>(0, (s, e) => s + e.amount);
    final pendingDebt = (ctx.balances?.memberBalances ?? const <MemberBalance>[])
        .fold<double>(0, (s, m) => s + math.max(0.0, m.netBalance));
    var score = 100;
    if (ctx.monthlyBudget != null && ctx.monthTotal > ctx.monthlyBudget!) {
      score -= 25;
    }
    if (ctx.pendingSettlements.isNotEmpty) score -= 10;
    if (ctx.duplicates.isNotEmpty) score -= 10;
    if (ctx.anomalies.isNotEmpty) score -= 10;
    score = score.clamp(30, 100);
    final topCat = ctx.catsMonth.isNotEmpty
        ? ctx.catsMonth.entries.first
        : (ctx.catsAll.isNotEmpty ? ctx.catsAll.entries.first : null);
    final budgetLine = ctx.monthlyBudget != null
        ? '₹${ctx.monthTotal.toStringAsFixed(0)} / ₹${ctx.monthlyBudget!.toStringAsFixed(0)}'
        : 'Not set (suggested ₹${ctx.suggestedBudget.toStringAsFixed(0)})';
    return '### Group Financial Health Report\n'
        '> **Health Score: $score/100**\n\n'
        '- **Total Room Spend:** ₹${totalAll.toStringAsFixed(0)} (${ctx.expenses.length} txns)\n'
        '- **This Month:** ₹${ctx.monthTotal.toStringAsFixed(0)} (${ctx.monthExps.length} txns)\n'
        '- **Budget:** $budgetLine\n'
        '- **Top Category:** ${topCat != null ? '${topCat.key} (₹${topCat.value.toStringAsFixed(0)})' : 'None'}\n'
        '- **Pending Dues:** ₹${pendingDebt.toStringAsFixed(0)} | **Duplicates:** ${ctx.duplicates.length} | **Outliers:** ${ctx.anomalies.length}';
  }

  static (int, int) _shiftMonth(int year, int month, int delta) {
    final total = (year * 12 + (month - 1)) + delta;
    return (total ~/ 12, (total % 12) + 1);
  }

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  static bool _matchesTopic(Expense e, String topicKey) {
    final kws = _billTopics[topicKey]?.$2 ?? const <String>[];
    final hay = '${e.title} ${e.description ?? ''} ${e.category}'.toLowerCase();
    return kws.any(hay.contains);
  }

  static String? _detectTopic(String lower) {
    for (final entry in _billTopics.entries) {
      for (final kw in entry.value.$2) {
        if (RegExp('\\b${RegExp.escape(kw)}\\b', caseSensitive: false)
            .hasMatch(lower)) {
          return entry.key;
        }
      }
    }
    return null;
  }

  static String? _detectCategory(String lower) {
    for (final entry in _categoryAliases.entries) {
      if (RegExp('\\b${RegExp.escape(entry.key)}\\b', caseSensitive: false)
          .hasMatch(lower)) {
        return entry.value;
      }
    }
    return null;
  }

  static List<double> _extractNumbers(String text) {
    final cleaned = text.replaceAll(',', '');
    return RegExp(r'(?<![A-Za-z0-9.])([0-9]+(?:\.[0-9]{1,2})?)')
        .allMatches(cleaned)
        .map((m) => double.tryParse(m.group(1)!))
        .whereType<double>()
        .toList();
  }

  static double? _extractRupeeAmount(String text) {
    final cleaned = text.replaceAll(',', '');
    final m1 = RegExp(
      r'(?:₹|rs\.?|inr)\s*([0-9]+(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (m1 != null) return double.tryParse(m1.group(1)!);
    final m2 = RegExp(
      r'\b([0-9]+(?:\.[0-9]{1,2})?)\s*(?:rs\.?|inr|rupees?|rupaye|ka|ki|ke)\b',
      caseSensitive: false,
    ).firstMatch(cleaned);
    if (m2 != null) return double.tryParse(m2.group(1)!);
    return null;
  }

  static DateTime? _parseTargetDate(String text, DateTime today) {
    final iso = RegExp(r'\b(20\d{2})-(\d{1,2})-(\d{1,2})\b').firstMatch(text);
    if (iso != null) {
      final y = int.tryParse(iso.group(1)!);
      final m = int.tryParse(iso.group(2)!);
      final d = int.tryParse(iso.group(3)!);
      if (y != null && m != null && d != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        return DateTime(y, m, d);
      }
    }
    final dm = RegExp(r'\b(\d{1,2})\s+([A-Za-z]{3,9})(?:\s+(20\d{2}))?\b')
        .firstMatch(text);
    if (dm != null) {
      final d = int.tryParse(dm.group(1)!);
      final m = _monthNames[dm.group(2)!.toLowerCase()];
      final y = dm.group(3) != null ? int.tryParse(dm.group(3)!) : today.year;
      if (y != null && m != null && d != null && d >= 1 && d <= 31) {
        return DateTime(y, m, d);
      }
    }
    return null;
  }

  static List<User> _findMentionedUsers(List<User> users, String text) {
    final out = <User>[];
    final seen = <int>{};
    for (final u in users) {
      if (seen.contains(u.id)) continue;
      final full = u.fullName.trim().toLowerCase();
      final first = full.split(' ').first;
      final uname = u.username.trim().toLowerCase();
      for (final tok in [full, first, uname]) {
        if (tok.length >= 2 &&
            RegExp('\\b${RegExp.escape(tok)}\\b', caseSensitive: false)
                .hasMatch(text)) {
          out.add(u);
          seen.add(u.id);
          break;
        }
      }
    }
    return out;
  }

  static bool _memberMatchesText(RoomMembership m, String text) {
    final full = m.user.fullName.trim().toLowerCase();
    final first = full.split(' ').first;
    final uname = m.user.username.trim().toLowerCase();
    for (final token in [full, first, uname]) {
      if (token.length >= 2 &&
          RegExp('\\b${RegExp.escape(token)}\\b', caseSensitive: false)
              .hasMatch(text)) {
        return true;
      }
    }
    return false;
  }

  static ({int? payerId, String? payerName, List<int> splitIds, List<String> splitNames})
  _extractSplitAndPayer({
    required String msg,
    required List<RoomMembership> members,
    int? currentUserId,
  }) {
    final lower = msg.toLowerCase();
    int? payerId = currentUserId;
    String? payerName;
    var remaining = msg;

    final selfPayer = RegExp(
      r'\b(?:paid\s+by\s+me|by\s+me|maine(?:\s+(?:diya|pay\s+kiya|bhar\s+diya))?|i\s+paid)\b',
      caseSensitive: false,
    );
    if (selfPayer.hasMatch(lower)) {
      payerId = currentUserId;
      payerName = members
          .where((m) => m.userId == currentUserId)
          .firstOrNull
          ?.user
          .fullName;
      remaining = remaining.replaceAll(selfPayer, ' ');
    } else {
      for (final m in members) {
        final first = m.user.fullName.trim().split(' ').first.toLowerCase();
        final uname = m.user.username.trim().toLowerCase();
        var matchedPayer = false;
        for (final token in [first, uname]) {
          if (token.length < 2) continue;
          final pat = RegExp(
            '\\b(?:paid\\s+by|by)\\s+${RegExp.escape(token)}\\b|'
            '\\b${RegExp.escape(token)}\\s+(?:ne\\s+(?:diya|pay\\s+kiya|bhar\\s+diya)|paid)\\b',
            caseSensitive: false,
          );
          if (pat.hasMatch(remaining)) {
            payerId = m.userId;
            payerName = m.user.fullName;
            remaining = remaining.replaceAll(pat, ' ');
            matchedPayer = true;
            break;
          }
        }
        if (matchedPayer) break;
      }
    }

    final remLower = remaining.toLowerCase();

    // 1. Exclusions ("bas rahul ko chhor ke", "except rahul", "rahul ke bina")
    if (_exclusionHints.hasMatch(remLower)) {
      var exclClause = remaining;
      final afterExcl = RegExp(
        r"\b(?:except|excluding|exclude|without|other\s+than|leave\s+out|not\s+including|not\s+include|don'?t\s+include|do\s+not\s+include|minus)\b\s+(.+)$",
        caseSensitive: false,
      ).firstMatch(remaining);
      final beforeExcl = RegExp(
        r'(.+?)\b(?:ko\s+)?(?:chh?o[dr]\s*ke|chh?o[dr]kar|ke\s+bina|ke\s+alawa|hata\s*ke|hata\s+do|nikal\s+do)\b',
        caseSensitive: false,
      ).firstMatch(remaining);
      if (afterExcl != null) {
        exclClause = afterExcl.group(1)!;
      } else if (beforeExcl != null) {
        final seg = beforeExcl.group(1)!;
        exclClause = seg.length > 60 ? seg.substring(seg.length - 60) : seg;
      }

      var excludedIds = members
          .where((m) => _memberMatchesText(m, exclClause))
          .map((m) => m.userId)
          .toSet();
      if (excludedIds.isEmpty) {
        excludedIds = members
            .where((m) => _memberMatchesText(m, remLower))
            .map((m) => m.userId)
            .toSet();
      }
      if (currentUserId != null &&
          RegExp(
            r'\b(?:mere\s+(?:alawa|bina)|mujhe\s+chh?o[dr]|except\s+me|without\s+me|excluding\s+me)\b',
            caseSensitive: false,
          ).hasMatch(remLower)) {
        excludedIds.add(currentUserId);
      }

      if (excludedIds.isNotEmpty) {
        final included = members
            .where((m) => !excludedIds.contains(m.userId))
            .toList();
        if (included.isNotEmpty) {
          return (
            payerId: payerId,
            payerName: payerName,
            splitIds: included.map((m) => m.userId).toList(),
            splitNames: included.map((m) => m.user.fullName).toList(),
          );
        }
      }
    }

    // 2. Self-only ("only me", "sirf mere liye", "just me")
    if (currentUserId != null &&
        RegExp(
          r'\b(?:only\s+me|just\s+me|sirf\s+(?:mere|apne)\s+liye|bas\s+mere\s+liye|khud\s+ke\s+liye)\b',
          caseSensitive: false,
        ).hasMatch(remLower) &&
        !members.any(
          (m) => m.userId != currentUserId && _memberMatchesText(m, remLower),
        )) {
      final selfMember = members
          .where((m) => m.userId == currentUserId)
          .firstOrNull;
      return (
        payerId: payerId,
        payerName: payerName,
        splitIds: [currentUserId],
        splitNames: [selfMember?.user.fullName ?? 'You'],
      );
    }

    // 3. Inclusions ("bas mere aur rahul ke liye", "only me and rahul", "split with amit")
    if (_inclusionHints.hasMatch(remLower) &&
        !RegExp(
          r'\b(?:sabke\s+liye|sab\s+ke\s+liye|everyone|all\s+members|sab\s+mein)\b',
          caseSensitive: false,
        ).hasMatch(remLower)) {
      final splitMembers = members
          .where((m) => _memberMatchesText(m, remLower))
          .toList();
      final splitIds = splitMembers.map((m) => m.userId).toList();
      final splitNames = splitMembers.map((m) => m.user.fullName).toList();

      final hasSelfRef = _selfRefHints.hasMatch(remLower);
      final hasSplitWith = RegExp(
        r'\b(?:split\s+with|share\s+with)\b',
        caseSensitive: false,
      ).hasMatch(remLower);
      if ((hasSelfRef || hasSplitWith) &&
          currentUserId != null &&
          !splitIds.contains(currentUserId)) {
        final selfMember = members
            .where((m) => m.userId == currentUserId)
            .firstOrNull;
        splitIds.insert(0, currentUserId);
        if (selfMember != null) {
          splitNames.insert(0, selfMember.user.fullName);
        }
      }
      if (splitIds.isNotEmpty) {
        return (
          payerId: payerId,
          payerName: payerName,
          splitIds: splitIds,
          splitNames: splitNames,
        );
      }
    }

    return (
      payerId: payerId,
      payerName: payerName,
      splitIds: const <int>[],
      splitNames: const <String>[],
    );
  }

  static AiChatResult? _handlePendingDraftFollowup({
    required String msg,
    required String lower,
    required bool isHindi,
    required AiExpenseDraft draft,
    Room? room,
    int? currentUserId,
  }) {
    if (RegExp(
      r'^(?:haan|ha|han|yes|yep|yeah|ok|okay|thik\s+hai|theek\s+hai|done|confirm|add\s+kar\s*do|save\s+kar\s*do|kar\s*do|jod\s+do|add\s+it|save\s+it)[!.\s]*$',
      caseSensitive: false,
    ).hasMatch(lower)) {
      return AiChatResult(
        reply: isHindi ? 'खर्च सेव कर रहा हूँ...' : 'Saving your expense...',
        intent: 'confirm_pending_draft',
        missingFields: const [],
        draft: draft,
        provider: 'local',
      );
    }

    final isExplicitEditCommand = RegExp(
      r'^(?:amount|title|naam|category|date|paid\s+by|payer|split|sabko|everyone|all\b)|'
      r'\b(?:kar\s*do|hata\s*do|nikal\s*do|change|update|edit)\b',
      caseSensitive: false,
    ).hasMatch(lower);

    final parsedNew = ReceiptAnalyzerService.parseReceiptText(msg);
    if (!isExplicitEditCommand && parsedNew.hasTitle && parsedNew.hasAmount) {
      return null;
    }

    final wantsEdit =
        isExplicitEditCommand ||
        _exclusionHints.hasMatch(lower) ||
        _inclusionHints.hasMatch(lower) ||
        RegExp(
          r'\b(?:sabko|everyone|all|amount|rs|₹|paid\s+by|payer|category|title|naam)\b',
          caseSensitive: false,
        ).hasMatch(lower);
    if (!wantsEdit) return null;

    final members =
        room?.memberships.where((m) => m.status == 'ACCEPTED').toList() ??
        <RoomMembership>[];
    var updated = draft;
    var changed = false;

    final amtMatch = RegExp(
      r'(?:₹|rs\.?|inr|amount)?\s*([0-9]{1,6}(?:\.[0-9]{1,2})?)\s*(?:kar\s*do|rs\.?|inr)?',
      caseSensitive: false,
    ).firstMatch(lower);
    if (amtMatch != null &&
        RegExp(r'\b(?:amount|kar\s*do|change|update|₹|rs)\b', caseSensitive: false)
            .hasMatch(lower)) {
      final val = double.tryParse(amtMatch.group(1)!);
      if (val != null && val > 0 && val <= 500000) {
        updated = updated.copyWith(amount: val);
        changed = true;
      }
    }

    if (RegExp(
      r'\b(?:sabke\s+liye|sabko|everyone|all\s+members|sab\s+mein)\b',
      caseSensitive: false,
    ).hasMatch(lower)) {
      updated = updated.copyWith(
        splitUserIds: const [],
        splitWithNames: const [],
      );
      changed = true;
    } else if (members.isNotEmpty) {
      final extracted = _extractSplitAndPayer(
        msg: msg,
        members: members,
        currentUserId: currentUserId,
      );
      if (extracted.payerName != null) {
        updated = updated.copyWith(
          paidById: extracted.payerId,
          paidByName: extracted.payerName,
        );
        changed = true;
      }
      if (extracted.splitIds.isNotEmpty) {
        if (_exclusionHints.hasMatch(lower) && updated.splitUserIds.isNotEmpty) {
          final toExclude = members
              .where((m) => _memberMatchesText(m, lower))
              .map((m) => m.userId)
              .toSet();
          final remaining = members
              .where(
                (m) =>
                    updated.splitUserIds.contains(m.userId) &&
                    !toExclude.contains(m.userId),
              )
              .toList();
          if (remaining.isNotEmpty) {
            updated = updated.copyWith(
              splitUserIds: remaining.map((m) => m.userId).toList(),
              splitWithNames: remaining.map((m) => m.user.fullName).toList(),
            );
            changed = true;
          }
        } else {
          updated = updated.copyWith(
            splitUserIds: extracted.splitIds,
            splitWithNames: extracted.splitNames,
          );
          changed = true;
        }
      }
    }

    if (!changed) return null;
    final splitLabel = updated.splitWithNames.isNotEmpty
        ? updated.splitWithNames.join(', ')
        : 'Everyone';
    return AiChatResult(
      reply: isHindi
          ? 'अपडेट हो गया: ${updated.title} • ₹${updated.amount!.toStringAsFixed(0)} (Split: $splitLabel)। सेव करने के लिए Add दबाएँ।'
          : 'Updated draft: ${updated.title} • ₹${updated.amount!.toStringAsFixed(0)} (Split: $splitLabel). Tap Add to save.',
      intent: 'create_expense',
      missingFields: const [],
      draft: updated,
      provider: 'local',
    );
  }

  static AiChatResult _buildDraftResult({
    required String msg,
    required String lower,
    required bool isHindi,
    required AnalyzedReceiptResult parsed,
    Room? room,
    int? currentUserId,
  }) {
    final members = room?.memberships
            .where((m) => m.status == 'ACCEPTED')
            .toList() ??
        <RoomMembership>[];

    final extracted = _extractSplitAndPayer(
      msg: msg,
      members: members,
      currentUserId: currentUserId,
    );

    final draft = AiExpenseDraft(
      title: parsed.title,
      amount: parsed.amount,
      category: parsed.category ?? 'Other',
      expenseDate: parsed.expenseDate ?? DateTime.now(),
      description: parsed.description,
      paidById: extracted.payerId,
      splitUserIds: extracted.splitIds,
      paidByName: extracted.payerName,
      splitWithNames: extracted.splitNames,
    );

    final splitLabel = draft.splitWithNames.isNotEmpty
        ? draft.splitWithNames.join(', ')
        : 'Everyone';

    return AiChatResult(
      reply: isHindi
          ? 'खर्च तैयार है: ${draft.title} • ₹${draft.amount!.toStringAsFixed(0)} (${draft.category ?? 'Other'}) • Split: $splitLabel। जोड़ने के लिए Add दबाएँ।'
          : 'Prepared expense: ${draft.title} for ₹${draft.amount!.toStringAsFixed(0)} (${draft.category ?? 'Other'}) • Split: $splitLabel. Tap Add to save.',
      intent: 'create_expense',
      missingFields: const [],
      draft: draft,
      provider: 'local',
    );
  }

  static AiDailySummary buildLocalDailySummary({
    required int roomId,
    required List<Expense> expenses,
    required DateTime targetDate,
    String language = 'en',
  }) {
    final dayExpenses = expenses
        .where(
          (e) =>
              e.expenseDate.year == targetDate.year &&
              e.expenseDate.month == targetDate.month &&
              e.expenseDate.day == targetDate.day,
        )
        .toList();

    final byCategory = <String, double>{};
    var total = 0.0;
    for (final e in dayExpenses) {
      total += e.amount;
      byCategory[e.category] = (byCategory[e.category] ?? 0) + e.amount;
    }

    if (dayExpenses.isEmpty) {
      return AiDailySummary(
        roomId: roomId,
        summaryDate: targetDate,
        language: language,
        totalAmount: 0,
        expenseCount: 0,
        byCategory: const {},
        summary: language.startsWith('hi')
            ? 'आज कोई खर्च दर्ज नहीं हुआ।'
            : 'No expenses were recorded today.',
        highlights: const [],
        suggestions: [
          language.startsWith('hi')
              ? 'रसीद या बिल स्कैन करके तुरंत खर्च जोड़ें।'
              : 'Scan a receipt or ask AI Chat to log today\'s first expense.',
        ],
        provider: 'local',
      );
    }

    final sortedCats = byCategory.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final biggest = [...dayExpenses]
      ..sort((a, b) => b.amount.compareTo(a.amount));
    final avg = total / dayExpenses.length;

    return AiDailySummary(
      roomId: roomId,
      summaryDate: targetDate,
      language: language,
      totalAmount: total,
      expenseCount: dayExpenses.length,
      byCategory: byCategory,
      summary: language.startsWith('hi')
          ? 'आज ${dayExpenses.length} खर्च दर्ज हुए, कुल ₹${total.toStringAsFixed(0)}। सबसे बड़ा खर्च ${biggest.first.title} का ₹${biggest.first.amount.toStringAsFixed(0)} था।'
          : 'You recorded ${dayExpenses.length} expenses today, totalling ₹${total.toStringAsFixed(0)}. The largest was ${biggest.first.title} at ₹${biggest.first.amount.toStringAsFixed(0)}.',
      highlights: [
        'Top category: ${sortedCats.first.key} (₹${sortedCats.first.value.toStringAsFixed(0)})',
        'Largest expense: ${biggest.first.title} (₹${biggest.first.amount.toStringAsFixed(0)})',
        'Average per entry: ₹${avg.toStringAsFixed(0)}',
      ],
      suggestions: const [
        'Verify splits in the Balances tab before settling up.',
      ],
      provider: 'local',
    );
  }

  static bool _prefersHindi(String text, String language) {
    final lang = language.trim().toLowerCase();
    if (lang.startsWith('hi')) return true;
    if (RegExp(r'[\u0900-\u097F]').hasMatch(text)) return true;
    return RegExp(
      r'\b(kya|kitna|kitne|kitni|kisko|kisne|kis|kaun|kaunsi|kaunsa|hisab|hisaab|kharch|kharcha|batao|dikhao|banao|karo|rakh|hatao|jodo|doodh|sabzi|aaj|kal|parso|mahina|mahine|hafte|hafta|paisa|paise|bachat|agar|toh|mein|mera|mere|meri|maine|hum|hamare)\b',
      caseSensitive: false,
    ).hasMatch(text);
  }
}

class _MonthStat {
  final int year;
  final int month;
  final String label;
  final double total;
  final int count;
  final Map<String, double> categories;
  final String? topCategory;

  const _MonthStat({
    required this.year,
    required this.month,
    required this.label,
    required this.total,
    required this.count,
    required this.categories,
    this.topCategory,
  });
}

class _RecurringBill {
  final String label;
  final Expense latest;
  final double avgAmount;
  final List<Expense> currentMonth;
  final List<Expense> lastMonth;
  final bool paidThisMonth;
  final DateTime nextDueDate;

  const _RecurringBill({
    required this.label,
    required this.latest,
    required this.avgAmount,
    required this.currentMonth,
    required this.lastMonth,
    required this.paidThisMonth,
    required this.nextDueDate,
  });
}

class _RoomCtx {
  final Room? room;
  final DateTime today;
  final DateTime yesterday;
  final (int, int) lastYm;
  final int daysInMonth;
  final int daysElapsed;
  final int daysRemaining;
  final List<User> members;
  final List<Expense> expenses;
  final List<Expense> monthExps;
  final List<Expense> lastMonthExps;
  final List<Expense> weekExps;
  final List<Expense> prevWeekExps;
  final List<Expense> todayExps;
  final List<Expense> yesterdayExps;
  final double monthTotal;
  final double lastMonthTotal;
  final double weekTotal;
  final double prevWeekTotal;
  final double todayTotal;
  final double yesterdayTotal;
  final Map<String, double> catsAll;
  final Map<String, double> catsMonth;
  final Map<String, double> catsLastMonth;
  final List<_MonthStat> months6;
  final List<(Expense, Expense)> duplicates;
  final List<(Expense, String)> anomalies;
  final Map<String, _RecurringBill> recurring;
  final double? monthlyBudget;
  final Map<String, double> categoryBudgets;
  final double suggestedBudget;
  final BalanceSummary? balances;
  final List<Settlement> settlements;
  final List<Settlement> verifiedSettlements;
  final List<Settlement> pendingSettlements;
  final int? currentUserId;

  const _RoomCtx({
    required this.room,
    required this.today,
    required this.yesterday,
    required this.lastYm,
    required this.daysInMonth,
    required this.daysElapsed,
    required this.daysRemaining,
    required this.members,
    required this.expenses,
    required this.monthExps,
    required this.lastMonthExps,
    required this.weekExps,
    required this.prevWeekExps,
    required this.todayExps,
    required this.yesterdayExps,
    required this.monthTotal,
    required this.lastMonthTotal,
    required this.weekTotal,
    required this.prevWeekTotal,
    required this.todayTotal,
    required this.yesterdayTotal,
    required this.catsAll,
    required this.catsMonth,
    required this.catsLastMonth,
    required this.months6,
    required this.duplicates,
    required this.anomalies,
    required this.recurring,
    required this.monthlyBudget,
    required this.categoryBudgets,
    required this.suggestedBudget,
    required this.balances,
    required this.settlements,
    required this.verifiedSettlements,
    required this.pendingSettlements,
    required this.currentUserId,
  });
}
