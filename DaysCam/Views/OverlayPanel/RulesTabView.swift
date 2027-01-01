import SwiftUI

/// The 設定檔 editing form: name, date and counting rule (PRD 0.2
/// FR-13, reshaped by #226 R-8／R-9 for 0.4, TASK-155 for 1.0).
///
/// Stands alone on purpose, like `StyleTabView`: the container that shows it
/// (today the panel's 內容 tab, from TASK-44 the profile edit page) builds a
/// `RulesTabModel` from the active profile and drops this view in.
///
/// Six rows in an iOS grouped-list block (名稱｜日期｜起算｜單位｜寫法｜「年」改成「歲」), each with its
/// label above its value, then a 天數預覽 block. The counting-rule choice is
/// a hand-drawn segmented control rather than a native `Picker(.segmented)` —
/// the native one clipped the longer "當天算第 1 天" label at narrow widths
/// (25.6).
struct RulesTabView: View {
    @ObservedObject var model: RulesTabModel
    @FocusState private var isNameFieldFocused: Bool
    @State private var nameSelection: TextSelection?
    @State private var didSelectName = false
    /// The unit whose checkbox is bouncing right now (#721).
    @State private var bouncingUnit: DisplayUnit?

    /// Whether this view adds its own `.tabbody` inset (12 vertical, 14
    /// horizontal). `ContentTabView` turns it off and applies the same inset
    /// once around both sub-tabs (TASK-38).
    var appliesOuterPadding: Bool = true

    /// When `true`, the name field takes focus with its text selected as the
    /// view appears (#226 R-7: a freshly created profile).
    var focusesNameOnAppear: Bool = false

    /// Minimum height of a row; also the height of the edit page's action rows.
    static let rowMinHeight: CGFloat = 48
    /// Minimum height of a 單位 checkbox, the smallest comfortable tap target.
    static let unitCheckboxMinHeight: CGFloat = 44
    /// Corner radius of the grouped block.
    static let blockCornerRadius: CGFloat = 12
    /// Horizontal inset of row content inside the grouped block.
    static let rowHorizontalPadding: CGFloat = 16
    /// Vertical inset of each row inside the grouped block.
    static let rowVerticalPadding: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                nameRow
                rowDivider
                startDateRow
                rowDivider
                countingRuleRow
                rowDivider
                unitRow
                rowDivider
                dayCountFormatRow
                rowDivider
                ageWordingRow
            }
            .background(
                RoundedRectangle(cornerRadius: Self.blockCornerRadius, style: .continuous)
                    .fill(CameraTheme.fill)
            )
            dayPreviewBlock
                .padding(.top, 16)
        }
        .padding(.vertical, appliesOuterPadding ? 12 : 0)
        .padding(.horizontal, appliesOuterPadding ? 14 : 0)
        .onAppear {
            guard focusesNameOnAppear else { return }
            // Focus first, then select once the field is first responder:
            // a selection set before that is dropped by the text field.
            DispatchQueue.main.async {
                isNameFieldFocused = true
            }
        }
        // A refused last-unit uncheck bounces the checkbox and taps the
        // haptic engine (absent on the simulator); the hint stays until the
        // next unit tap or until the page goes away (#721, FR-11.3).
        .onChange(of: model.lastUnitRejectionSerial) { _, _ in
            guard let unit = model.lastUnitRejection else { return }
            bounce(unit)
        }
        .sensoryFeedback(.warning, trigger: model.lastUnitRejectionSerial)
        .onDisappear { model.dismissHint() }
        .onChange(of: isNameFieldFocused) { _, isFocused in
            if isFocused {
                selectNameOnFirstFocus()
            } else {
                model.endEditingName()
            }
        }
        .alert("無法儲存", isPresented: Binding(get: { model.lastError != nil },
                                             set: { if !$0 { model.lastError = nil } })) {
            Button("好") { model.lastError = nil }
        } message: {
            Text("請再試一次。")
        }
    }

    private func selectNameOnFirstFocus() {
        guard focusesNameOnAppear, !didSelectName else { return }
        didSelectName = true
        DispatchQueue.main.async {
            let name = model.nameDraft
            nameSelection = TextSelection(range: name.startIndex..<name.endIndex)
        }
    }

    private var rowDivider: some View {
        Divider().padding(.leading, Self.rowHorizontalPadding)
    }

    /// Small gray label above a row's value.
    private func rowLabel(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundColor(CameraTheme.inkSecondary)
    }

    // MARK: - 名稱 (FR-13.2, A-5)

    private var nameRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            rowLabel("名稱")
            TextField(model.namePlaceholder, text: Binding(
                get: { model.nameDraft },
                set: { model.setName($0) }
            ), selection: $nameSelection)
            .font(.system(size: 17, weight: .semibold))
            .foregroundColor(CameraTheme.ink)
            .multilineTextAlignment(.leading)
            .focused($isNameFieldFocused)
            .submitLabel(.done)
            .onSubmit { model.endEditingName() }
            .accessibilityLabel("名稱")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Self.rowHorizontalPadding)
        .padding(.vertical, Self.rowVerticalPadding)
    }

    // MARK: - 日期 (FR-13.3)

    /// Any date, past or future (TASK-94 #393, human 2026-10-10): a future
    /// start date reads 還有 N 天 (#250) until the day arrives. The old
    /// upper bound of today (0.1 §7.2 UI layer) is gone.
    private var startDateRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            rowLabel("日期")
            // The picker and the short text sit on one line; when the text
            // size leaves no room for both, the short text drops below (#751).
            ViewThatFits(in: .horizontal) {
                HStack {
                    startDatePicker
                    Spacer(minLength: 10)
                    todayShortLabel
                }
                VStack(alignment: .leading, spacing: 6) {
                    startDatePicker
                    todayShortLabel
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Self.rowHorizontalPadding)
        .padding(.vertical, Self.rowVerticalPadding)
    }

    private var startDatePicker: some View {
        DatePicker("日期", selection: Binding(
            get: { model.startDateAsDate },
            set: { model.setStartDate($0) }
        ), displayedComponents: .date)
        .labelsHidden()
        .accessibilityIdentifier("startDatePicker")
        .datePickerStyle(.compact)
        // The system's compact picker cannot shrink: past this size it alone
        // would be wider than the screen (#751).
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    private var todayShortLabel: some View {
        Text(model.todayShortText)
            .font(.subheadline.weight(.semibold))
            .foregroundColor(CameraTheme.activeText)
            .lineLimit(1)
            .accessibilityIdentifier("rulesDateShortText")
    }

    // MARK: - 起算 (FR-13.4)

    private var countingRuleRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            rowLabel("起算")
            // Side by side while both labels fit on one line, stacked when
            // the text size leaves no room (#751).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    countingRuleButton(.dayOne, label: RulesTabModel.countingRuleDayOneLabel)
                    countingRuleButton(.dayZero, label: RulesTabModel.countingRuleDayZeroLabel)
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(CameraTheme.fill)
                )
                VStack(spacing: 0) {
                    countingRuleButton(.dayOne, label: RulesTabModel.countingRuleDayOneLabel)
                    countingRuleButton(.dayZero, label: RulesTabModel.countingRuleDayZeroLabel)
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(CameraTheme.fill)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Self.rowHorizontalPadding)
        .padding(.vertical, Self.rowVerticalPadding)
    }

    private func countingRuleButton(_ rule: CountingRule, label: String) -> some View {
        let isSelected = model.profile.countingRule == rule
        return Button {
            model.setCountingRule(rule)
        } label: {
            // Two equal cells filling the row, one line each, never clipped:
            // at 375pt a cell is ~150pt wide against ~90pt of text (25.6).
            Text(label)
                .font(.footnote.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .foregroundColor(isSelected ? CameraTheme.ink : CameraTheme.inkSecondary)
                .frame(maxWidth: .infinity, minHeight: 32)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(.systemBackground))
                            .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 單位與「歲」 (#721)

    private var unitRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                rowLabel("單位")
                Spacer(minLength: 0)
                // Always laid out at the same height, so the hint coming and
                // going never moves a row below it.
                Text(model.visibleHint ?? " ")
                    .font(.footnote)
                    .foregroundColor(CameraTheme.inkSecondary)
                    .lineLimit(1)
                    .opacity(model.visibleHint == nil ? 0 : 1)
                    .animation(.easeOut(duration: 0.2), value: model.visibleHint)
                    .accessibilityHidden(model.visibleHint == nil)
                    .accessibilityIdentifier("rulesUnitHint")
            }
            // Four equal columns, each checkbox centered in its own; 2×2 when
            // the text size leaves no room for four on one line (#751).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    ForEach(DisplayUnit.allCases, id: \.self) { unit in
                        unitCheckbox(unit).frame(maxWidth: .infinity)
                    }
                }
                VStack(spacing: 0) {
                    unitPair(.year, .month)
                    unitPair(.week, .day)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.rowMinHeight, alignment: .leading)
        .padding(.horizontal, Self.rowHorizontalPadding)
        .padding(.vertical, Self.rowVerticalPadding)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rulesUnitRow")
    }

    private func unitPair(_ first: DisplayUnit, _ second: DisplayUnit) -> some View {
        HStack(spacing: 0) {
            unitCheckbox(first).frame(maxWidth: .infinity)
            unitCheckbox(second).frame(maxWidth: .infinity)
        }
    }

    private func unitCheckbox(_ unit: DisplayUnit) -> some View {
        let isChecked = model.profile.displayUnits.contains(unit)
        // The last checked unit looks like the others: tapping it is refused
        // by the model and answered with a bounce, a haptic and a hint.
        return Button {
            model.toggleUnit(unit)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 20))
                    .foregroundColor(isChecked ? CameraTheme.active : CameraTheme.inkTertiary)
                    .scaleEffect(bouncingUnit == unit ? 1.3 : 1)
                Text(unitName(unit)).font(.subheadline).foregroundColor(CameraTheme.ink)
            }
            // The tap target's floor at every text size; the text alone only
            // reaches it at the largest sizes (#751, #815).
            .frame(minHeight: Self.unitCheckboxMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChecked ? [.isSelected] : [])
        .accessibilityIdentifier("rulesUnit_\(unit.rawValue)")
    }

    /// The checkbox label; the year reads 歲 while `useAgeWording` is on,
    /// checked or not (TASK-139 #486).
    private func unitName(_ unit: DisplayUnit) -> String {
        switch unit {
        case .year: return model.profile.useAgeWording ? "歲" : "年"
        case .month: return "月"
        case .week: return "週"
        case .day: return "天"
        }
    }

    private func bounce(_ unit: DisplayUnit) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.35)) { bouncingUnit = unit }
        UIAccessibility.post(notification: .announcement, argument: RulesTabModel.lastUnitHint)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            withAnimation(.easeOut(duration: 0.15)) { bouncingUnit = nil }
        }
    }

    // MARK: - 寫法 (#747)

    /// Always shown: the wording also decides the wall badges, the viewer
    /// title and the camera HUD, whatever the overlay switches say.
    private var dayCountFormatRow: some View {
        DayCountFormatRows(format: model.profile.dayCountFormat,
                           isApplied: model.profile.displayUnits == [.day]) {
            model.setDayCountFormat($0)
        }
        .padding(.horizontal, Self.rowHorizontalPadding)
    }

    /// Always enabled, whatever is checked: it renames the year checkbox
    /// instead (TASK-139 #486).
    private var ageWordingRow: some View {
        HStack(spacing: 8) {
            // The switch carries the label for VoiceOver.
            Text("「年」改成「歲」")
                .font(.subheadline)
                .foregroundColor(CameraTheme.ink)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle("「年」改成「歲」", isOn: Binding(
                get: { model.profile.useAgeWording },
                set: { model.setUseAgeWording($0) }
            ))
            .tint(CameraTheme.accentControl)
            .labelsHidden()
            .accessibilityIdentifier("rulesAgeWordingToggle")
        }
        .frame(maxWidth: .infinity, minHeight: Self.rowMinHeight, alignment: .leading)
        .padding(.horizontal, Self.rowHorizontalPadding)
        .padding(.vertical, Self.rowVerticalPadding)
    }

    // MARK: - 天數預覽 (FR-13.7, TASK-155)

    /// 「天數預覽」: today's row, then (for a future date) the day before, the
    /// day of and the day after. Not interactive; one VoiceOver element.
    private var dayPreviewBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(RulesTabModel.dayPreviewTitle)
                .font(.footnote)
                .foregroundColor(CameraTheme.inkSecondary)
                .padding(.horizontal, Self.rowHorizontalPadding)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(model.dayPreviewRows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        HStack(spacing: 4) {
                            Text(row.dateLabel)
                            if row.isStartDay { Text(RulesTabModel.timelineStartDayMarker) }
                        }
                        .font(.subheadline.weight(row.isEmphasized ? .bold : .regular))
                        .foregroundColor(dateLabelColor(for: row))
                        .frame(minWidth: 72, alignment: .leading)
                        Text(row.text)
                            .font(.subheadline.weight(row.isToday ? .bold : .regular))
                            .foregroundColor(CameraTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, Self.rowHorizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Self.blockCornerRadius, style: .continuous)
                    .fill(CameraTheme.fill.opacity(0.5))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Self.blockCornerRadius, style: .continuous)
                    .strokeBorder(CameraTheme.ink.opacity(0.1), lineWidth: 1)
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.dayPreviewSpokenText)
        .accessibilityIdentifier("rulesDayPreview")
    }

    /// The start day's date label takes the theme color so the target day stands out (#544).
    private func dateLabelColor(for row: RulesTabModel.DayPreviewRow) -> Color {
        if row.isStartDay { return CameraTheme.activeText }
        return row.isToday ? CameraTheme.ink : CameraTheme.inkSecondary
    }
}

// MARK: - Preview

private func previewProfile(name: String = "小寶", unitsAndDate: Bool = false) -> CameraProfile {
    CameraProfile(name: name,
                 startDate: DateComponents(year: 2026, month: 1, day: 1),
                 showDate: unitsAndDate,
                 displayUnits: unitsAndDate ? [.year, .month] : [.day])
}

@MainActor
private func previewModel(name: String = "小寶", unitsAndDate: Bool = false) -> RulesTabModel {
    RulesTabModel(profile: previewProfile(name: name, unitsAndDate: unitsAndDate),
                 calculator: DayCountCalculator(now: { DateFixtureForPreview.fakeToday })) { _ in }
}

/// A fixed "today" so the preview's start-date upper bound and rendered
/// count are stable, matching the shared test scenario
/// (`DAYSCAM_FAKE_TODAY=2026-01-10`) documented in `docs/CONVENTIONS.md`.
private enum DateFixtureForPreview {
    static let fakeToday: Date = {
        var components = DateComponents()
        components.year = 2026
        components.month = 1
        components.day = 10
        components.hour = 8
        return Calendar(identifier: .gregorian).date(from: components) ?? Date()
    }()
}

#Preview("三列完整 · iPhone SE 寬度 (375pt)") {
    RulesTabView(model: previewModel())
        .frame(width: 375)
        .padding(.vertical, 12)
        .background(Color(.systemBackground))
}

#Preview("第 0 天 · iPhone SE 寬度 (375pt)") {
    let model = previewModel()
    model.setCountingRule(.dayZero)
    return RulesTabView(model: model)
        .frame(width: 375)
        .padding(.vertical, 12)
        .background(Color(.systemBackground))
}

#Preview("名稱聚焦全選 · iPhone SE 寬度 (375pt)") {
    RulesTabView(model: previewModel(), focusesNameOnAppear: true)
        .frame(width: 375)
        .padding(.vertical, 12)
        .background(Color(.systemBackground))
}

#Preview("單位勾年月、日期開：預覽仍印名稱＋天數 · iPhone SE 寬度 (375pt)") {
    RulesTabView(model: previewModel(unitsAndDate: true))
        .frame(width: 375)
        .padding(.vertical, 12)
        .background(Color(.systemBackground))
}
