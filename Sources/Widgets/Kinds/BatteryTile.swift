import AppKit
import SwiftUI

/// Charge for the Mac and whatever Bluetooth accessories are connected.
///
/// The configured devices (the Mac by default) keep their slots. With
/// 显示蓝牙设备 on, up to `BatteryShelf.accessorySlots` more slots go to
/// connected accessories, chosen by `BluetoothBatteries.tilePicks`: a
/// battery at or below 20% first, then earbuds and headphones, mouse,
/// trackpad, keyboard, controller, speaker. The panel lists all of them.
struct BatteryTile: View {
    var instance: WidgetInstance
    var context: WidgetContext

    /// 「外观 ▸ 颜色」：选了颜色时水、外圈、电量那一截换成所选颜色，默认照旧
    /// 按电量上色（规则在 `BatteryTheme`）。
    @Environment(\.widgetTint) private var tintStyle
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        WidgetSurface {
            if layout == ProFeatures.batteryMagneticLayout {
                MagneticTile(vertical: context.position.isVertical)
            } else if context.position.isVertical {
                column
            } else {
                switch layout {
                case "icon": icons
                // Four stable device slots, no matter when accessories connect.
                case "multi": multiDeviceRings
                // The single-device card keeps its look until an accessory
                // connects; then the same space holds a row of gauges.
                case "status" where slots.count == 1: status(slots[0])
                default: gauges
                }
            }
        }
        // Mac 电量低于 20% 又没接电源时小熊猫举爪提醒，充满时挥爪一次；其余时间不画。
        // 只放在右上角确实空着的卡片上（见 `showsPandaCue`），最小号，收在卡片里面，不挡数字。
        .overlay(alignment: .topTrailing) {
            if pandaCueVisible {
                BatteryPandaCueView(size: PandaStage.mini.side)
                    .padding(4)
            }
        }
        // A reminder going out flashes the tile twice, so a glance at the
        // shelf says which widget the notification came from.
        .phaseAnimator([0.0, 1.0, 0.0, 1.0, 0.0],
                       trigger: context.isPreview ? 0 : BatteryAlerts.shared.pulse) { content, glow in
            content
                .scaleEffect(1 + 0.05 * glow)
                .brightness(0.18 * glow)
        } animation: { _ in .easeInOut(duration: 0.22) }
        // ponytail: start-only; one sampler feeds every battery tile.
        .onAppear { if !context.isPreview { BatteryMetrics.shared.start() } }
    }

    // MARK: Layouts

    /// Dedicated four-ring card. Absent devices show a dash, never a guessed
    /// percentage. The same battery sampler powers tiles and detail panels.
    /// 图标画得更实（中号字重、圆里一层淡底），悬停写设备名、连接状态和更新时间。
    private var multiDeviceRings: some View {
        HStack(spacing: 8) {
            ForEach(multiSlots) { slot in
                let reading = reading(slot)
                let change = flash(slot)
                VStack(spacing: 7) {
                    iconRing(slot, reading, diameter: 52, emphasized: true, flash: change)
                    // 配件连上、断开、电量低时，数字那一行换成小胶囊 2 到 3 秒；数字留着占位，高度不跳。
                    ZStack {
                        iconReading(reading, size: 17, available: 68)
                            .opacity(change == nil ? 1 : 0)
                        if let change {
                            AccessoryFlashCapsule(change: change)
                                .transition(.opacity)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: change)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(displayName(slot))
                .accessibilityValue("\(percentText(reading)) \(powerLine(reading))")
                .help(hoverText(slot, reading))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 小熊猫电量提醒放不放在这张卡片的右上角：只放在有 Mac 那一格、右上角又空着的样式上，
    /// 即单台设备的电量卡片（字在左边）和多设备四圆环（圆环居中，角上留白）。竖排、电池格、
    /// 仅图标和多台设备的电量卡片，右上角就是数字或圆环，不放，面板里照样有。
    /// 右上角这一刻有没有小熊猫（预览里没有）。
    private var pandaCueVisible: Bool {
        !context.isPreview && showsPandaCue && BatteryPandaCueView.shown != nil
    }

    private var showsPandaCue: Bool {
        guard !context.position.isVertical else { return false }
        switch layout {
        case "multi": return true
        case "status": return slots.count == 1 && devices.contains(.mac)
        default: return false
        }
    }

    /// 多设备卡片这一格现在的轻提示（配件连上、断开、电量跌破 20%）；Mac 和预览没有。
    private func flash(_ slot: Slot) -> AccessoryChange? {
        guard !context.isPreview, let key = slot.flashKey else { return nil }
        return BatteryMetrics.shared.accessoryFlash(id: key.id, group: key.group)
    }

    /// 迷你卡片和悬停里的设备名：Mac 写 MacBook，其余照设备自己的名字。
    private func displayName(_ slot: Slot) -> String {
        slot.isMac ? BatteryWords.macName : slot.name
    }

    /// 「接通电源 · 未充电」这类电源说明（`BatteryWords.powerLine`）。
    private func powerLine(_ reading: Reading) -> String {
        BatteryWords.powerLine(level: reading.level, charging: reading.charging, onPower: reading.onPower,
                               present: reading.present,
                               charged: reading.onPower && !context.isPreview && BatteryMetrics.shared.power.charged,
                               unreadable: reading.unreadable, stale: reading.stale)
    }

    /// 迷你卡片放不下整句时的短说法：「未充电」「正在充电」「已充满」「使用电池」「未连接」。
    private func shortPowerLine(_ reading: Reading) -> String {
        guard reading.present else { return BatteryWords.absentWord(unreadable: reading.unreadable) }
        if reading.stale { return BatteryWords.staleWord }
        return BatteryWords.chargeWord(level: reading.level, charging: reading.charging, onPower: reading.onPower,
                                       charged: reading.onPower && !context.isPreview
                                           && BatteryMetrics.shared.power.charged)
            ?? BatteryWords.source(onPower: reading.onPower, charging: reading.charging)
    }

    /// 悬停说明：设备名；已连接 · 80% · 接通电源 · 未充电（或未连接）；更新于 15:32。
    /// 预览里没有真实采样，不写更新时间。
    private func hoverText(_ slot: Slot, _ reading: Reading) -> String {
        BatteryWords.hover(name: displayName(slot), level: reading.level, charging: reading.charging,
                           onPower: reading.onPower, present: reading.present,
                           charged: reading.onPower && !context.isPreview && BatteryMetrics.shared.power.charged,
                           unreadable: reading.unreadable, stale: reading.stale,
                           updated: context.isPreview ? nil : (reading.readAt ?? BatteryMetrics.shared.sampledAt),
                           now: .now)
    }

    /// The first three slots never change position. The fourth prefers a mouse,
    /// falling back to another connected peripheral with a reported battery.
    private var multiSlots: [Slot] {
        let metrics = BatteryMetrics.shared
        let mac: Slot = .fixed(.mac, source: nil)
        guard BatteryShelf.showsBluetooth(instance.config) else { return [mac] }
        let buds: Slot = .fixed(.pods, source: context.isPreview ? nil : metrics.source(of: .pods))
        let caseSlot: Slot = .fixed(.podsCase, source: context.isPreview ? nil : metrics.source(of: .podsCase))
        let peripheral: Slot
        if context.isPreview {
            peripheral = .accessory(BluetoothBattery(id: "preview.mouse", name: tr("鼠标"),
                                                     kind: .mouse, main: 89))
        } else {
            // 耳机那一格已经在读的设备（比如带左右耳的非 AirPods 耳机）不再放进第四格，免得同一台画两遍。
            // 电量读得到的优先，连着但读不到的那台写「电量不可获取」（`BluetoothBatteries.peripheralPick`）。
            let budsID = metrics.slotSources[.pods]
            if let candidate = BluetoothBatteries.peripheralPick(metrics.accessories, excluding: budsID) {
                peripheral = .accessory(candidate)
            } else {
                peripheral = .unavailable(id: "peripheral", name: tr("鼠标"),
                                          symbol: BatterySymbol.resolve(AccessoryKind.mouse.symbol))
            }
        }
        return [mac, buds, caseSlot, peripheral]
    }

    @ViewBuilder
    private func status(_ slot: Slot) -> some View {
        let reading = reading(slot)
        let symbol = Image(systemName: slot.symbol)
            .font(.system(size: 20, weight: .regular))
            .foregroundStyle(reading.present ? WidgetStyle.primary : WidgetStyle.secondary)

        if context.position.isVertical {
            // A column has the height for the stacked card this was drawn as.
            VStack(spacing: 4) {
                symbol
                percent(reading, size: 30)
                Text(caption(reading))
                    .font(WidgetStyle.caption(12))
                    .foregroundStyle(WidgetStyle.secondary)
            }
            .lineLimit(1)
        } else {
            // A bottom shelf is a 58pt strip: three stacked rows overflow it
            // and the caption gets sliced off. Lay it out across instead.
            // 经典和液态原来是图标外一圈百分比圆环，现在画横向电池（见
            // `BatteryStatusCell`），液态外观里装的是会晃的水；其余外观画它们
            // 自己的仪表。电池格那边经典和液态都换成了沙漏，这里不变。
            HStack(spacing: 10) {
                let shown = look(for: slot)
                if BatteryStatusCell.drawsCell(look: shown.rawValue) {
                    // 经典和液态：画一块横向电池，百分比写在电池里，右边两行字。字一律 13pt 不缩小：
                    // 「MacBook · 80%」「接通电源 · 未充电」放得下就写全，放不下（168 宽的卡片、英文）
                    // 换成短的「MacBook」「未充电」（电量已经写在电池里），再放不下才截断。
                    // 右上角有小熊猫时字给它让出位置，不压在它下面。
                    let reserve: CGFloat = pandaCueVisible ? PandaStage.mini.side + 4 : 0
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            statusCell(slot, reading, liquid: shown == .liquid)
                            statusWords(slot, reading, compact: false)
                                .fixedSize()
                        }
                        .padding(.trailing, reserve)
                        HStack(spacing: 10) {
                            statusCell(slot, reading, liquid: shown == .liquid)
                            statusWords(slot, reading, compact: true)
                                .fixedSize()
                        }
                        .padding(.trailing, reserve)
                        HStack(spacing: 10) {
                            statusCell(slot, reading, liquid: shown == .liquid)
                            statusWords(slot, reading, compact: true)
                        }
                        .padding(.trailing, reserve)
                    }
                } else {
                    BatteryGauge(look: shown, state: gaugeState(slot), diameter: 40,
                                 center: shown == .panda ? .none : .symbol(slot.symbol),
                                 isPreview: context.isPreview, theme: theme)
                    TileReading(value: BatteryWords.title(name: displayName(slot), level: reading.level,
                                                          present: reading.present),
                                caption: powerLine(reading), valueSize: 15)
                        .modifier(BatteryPlugBounce(trigger: gaugeState(slot).pluggedAt))
                        .help(hoverText(slot, reading))
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// 「MacBook · 80%」，下面「接通电源 · 未充电」：设备、电量、电源一眼看清。`compact` 时
    /// 只写「MacBook」和「未充电」「使用电池」这种短词。13pt，放不下时截断，不缩到 13pt 以下。
    private func statusWords(_ slot: Slot, _ reading: Reading, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: CGFloat(DockMetrics.lineSpacing)) {
            Text(compact ? displayName(slot)
                         : BatteryWords.title(name: displayName(slot), level: reading.level,
                                              present: reading.present))
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(statusCaptionColor(reading))
            Text(compact ? shortPowerLine(reading) : powerLine(reading))
                .font(.system(size: 13))
                .foregroundStyle(WidgetStyle.secondary)
        }
        .help(hoverText(slot, reading))
        .lineLimit(1)
        .modifier(BatteryPlugBounce(trigger: gaugeState(slot).pluggedAt))
    }

    /// 电量样式的电池：约 61 x 29 的横向电池，百分比写在里面，充电时数字前面
    /// 一道闪电。压在电量那一截上的数字反色（见 `BatteryStatusCell.inkOnFill`），
    /// 低电量时那一截变橙、变红。
    private func statusCell(_ slot: Slot, _ reading: Reading, liquid: Bool) -> some View {
        let size = BatteryStatusCell.cellSize(cardHeight: 58)
        let width = CGFloat(size.width)
        let height = CGFloat(size.height)
        let fill = ShapeMeters.cellFill(level: reading.level, present: reading.present)
        let tone = ShapeMeters.cellTone(level: reading.level, charging: reading.charging, present: reading.present)
        let geometry = BatteryStatusCell.geometry(long: Double(width), short: Double(height))
        let label = statusLabel(reading, height: height)
            .frame(width: CGFloat(geometry.bodyLong), height: height)
        let state = gaugeState(slot)
        return BatteryCellShape(fill: fill, tone: tone, charging: reading.charging, vertical: false,
                                liquid: liquid,
                                moving: !context.isPreview && ShelfVisibility.shared.cardsOnScreen,
                                showsBolt: false,
                                lowPower: state.lowPower, pluggedAt: state.pluggedAt,
                                unpluggedAt: state.unpluggedAt, theme: theme)
            .frame(width: width, height: height)
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    label.foregroundStyle(reading.present ? WidgetStyle.primary : WidgetStyle.secondary)
                    switch BatteryStatusCell.inkOnFill(tone: tone, liquid: liquid, themed: theme != nil) {
                    case .none:
                        EmptyView()
                    case .white:
                        label.foregroundStyle(Color.white)
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: CGFloat(geometry.fillEnd(fill)))
                            }
                    case .inverted:
                        label.foregroundStyle(Color(nsColor: .textBackgroundColor))
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: CGFloat(geometry.fillEnd(fill)))
                            }
                    case .onTheme:
                        label.foregroundStyle(themeInk)
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: CGFloat(geometry.fillEnd(fill)))
                            }
                    }
                }
                .allowsHitTesting(false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("电量"))
            .accessibilityValue(percentText(reading))
    }

    /// 电池里的字：充电时一道闪电，数字加一个小一号的 %；没连上是“-”。
    private func statusLabel(_ reading: Reading, height: CGFloat) -> some View {
        let size = (height * 0.46).rounded()
        return HStack(spacing: 1) {
            if reading.charging, reading.present {
                Image(systemName: "bolt.fill")
                    .font(.system(size: size * 0.72, weight: .bold))
            }
            Text(BatteryStatusCell.label(level: reading.level, present: reading.present))
                .font(.system(size: size, weight: .bold))
                .monospacedDigit()
                .rollingValue(BatteryStatusCell.label(level: reading.level, present: reading.present))
            if reading.present {
                Text("%")
                    .font(.system(size: size * 0.68, weight: .bold))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 3)
    }

    /// 状态那一行：低电量时跟电池一起变色，其余是普通的前景色。
    private func statusCaptionColor(_ reading: Reading) -> Color {
        switch ShapeMeters.cellTone(level: reading.level, charging: reading.charging, present: reading.present) {
        case .low: Color(hex: "#FF9F0A")
        case .critical: Color(hex: "#FF453A")
        case .absent: WidgetStyle.secondary
        case .normal: WidgetStyle.primary
        }
    }

    /// 电池格（存的值仍是 gauge，原来的“百分比圆环”）：经典和液态外观都画
    /// 沙漏，沙量就是电量（`BatteryHourglass.drawsHourglass`）。只有一台设备时
    /// 沙漏旁边写大号百分比和状态；多台设备时每台一个小沙漏，下面写百分比。
    /// 像素电池、能量粒子、小熊猫照旧画它们自己的；小熊猫外观里非 Mac 的
    /// 设备本来走液态，所以也是沙漏。
    private var gauges: some View {
        let axis = ShapeMeters.cellAxis(deviceCount: slots.count)
        return HStack(spacing: 0) {
            ForEach(slots) { slot in
                let reading = reading(slot)
                Group {
                    let shown = look(for: slot)
                    if BatteryHourglass.drawsHourglass(look: shown.rawValue) {
                        // 经典和液态外观的电池格都画沙漏，沙量就是电量（见 `BatteryHourglass`）。
                        if axis == .horizontal {
                            horizontalHourglass(slot, reading)
                        } else {
                            VStack(spacing: 3) {
                                hourglass(slot, reading)
                                    .frame(width: 22, height: 30)
                                hourglassPercent(reading, size: 13)
                            }
                        }
                    } else {
                        BatteryGauge(look: shown, state: gaugeState(slot), diameter: 42,
                                     center: shown == .panda ? .none : .symbol(slot.symbol),
                                     isPreview: context.isPreview, theme: theme)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(slot.name)
                .accessibilityValue("\(percentText(reading)) \(caption(reading))")
                .help("\(slot.name) \(percentText(reading))")
            }
        }
        .lineLimit(1)
    }

    /// 一台设备：沙漏旁边写大号百分比和状态，窄卡片写在下面。
    private func horizontalHourglass(_ slot: Slot, _ reading: Reading) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                hourglass(slot, reading)
                    .frame(width: 34, height: 46)
                VStack(alignment: .leading, spacing: 1) {
                    hourglassPercent(reading, size: 22)
                    Text(caption(reading))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(hourglassCaptionColor(reading))
                }
                .lineLimit(1)
                .fixedSize()
            }
            VStack(spacing: 3) {
                hourglass(slot, reading)
                    .frame(width: 22, height: 30)
                hourglassPercent(reading, size: 13)
            }
        }
    }

    /// 电池格（经典、液态外观）的沙漏：充电时上泡的沙往下流（20 帧），减少动态效果时静止；
    /// 默认红黄绿，选了颜色时沙子整体是主题色。
    private func hourglass(_ slot: Slot, _ reading: Reading, showsBolt: Bool = true) -> some View {
        let state = gaugeState(slot)
        return BatteryHourglassCell(level: reading.level, present: reading.present, charging: reading.charging,
                                    lowPower: state.lowPower,
                                    visible: !context.isPreview && ShelfVisibility.shared.cardsOnScreen,
                                    theme: theme, showsBolt: showsBolt)
    }

    /// 沙漏旁的数字：20% 及以下没在充电时变红（默认和选了颜色都一样），
    /// 其余是普通前景色，% 小一号。
    @ViewBuilder
    private func hourglassPercent(_ reading: Reading, size: CGFloat) -> some View {
        if reading.present {
            let warns = BatteryHourglass.numberWarns(level: reading.level, charging: reading.charging,
                                                     present: reading.present)
            let value = Int((min(max(reading.level, 0), 1) * 100).rounded())
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(value)")
                    .font(.system(size: size, weight: .bold))
                    .monospacedDigit()
                    .rollingValue(value)
                Text("%")
                    .font(.system(size: max(13, size * 0.6), weight: .bold))
                    .opacity(warns ? 1 : 0.8)
            }
            .foregroundStyle(warns ? BatteryTheme.warningRed.swiftUI : WidgetStyle.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        } else {
            Text("-")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(WidgetStyle.secondary)
        }
    }

    /// 沙漏旁的状态字：报警时和数字一起变红，其余是次要色。
    private func hourglassCaptionColor(_ reading: Reading) -> Color {
        BatteryHourglass.numberWarns(level: reading.level, charging: reading.charging, present: reading.present)
            ? BatteryTheme.warningRed.swiftUI : WidgetStyle.secondary
    }

    /// Low batteries earn a colour. Everything else stays the neutral fill, so
    /// the tile is not a traffic light while nothing is wrong.
    private func tint(_ reading: Reading) -> Color {
        guard reading.present, !reading.charging else { return present }
        if reading.level <= 0.10 { return Color(hex: "#FF453A") }
        if reading.level <= 0.20 { return Color(hex: "#FF9F0A") }
        return present
    }

    private func percentText(_ reading: Reading) -> String {
        reading.present ? "\(Int((min(max(reading.level, 0), 1) * 100).rounded()))%" : "-"
    }

    /// 仅图标：每台设备是设备图标外一圈细电量环，右边大号百分比；充电时数字
    /// 前一道小闪电，20% 及以下没在充电时数字和环变红。一格放不下时先去掉
    /// % 符号再缩小（`BatteryHourglass.readingFit`）。
    private var icons: some View {
        GeometryReader { outer in
            let count = CGFloat(max(1, slots.count))
            let gap = CGFloat(BatteryHourglass.iconSlotGap)
            let slotWidth = (outer.size.width - gap * (count - 1)) / count
            // 卡片被扩展栏拉宽拉高时（面板里常见），一格放得下就用大一号的：
            // 更大的环、更大的数字，数字下面一行状态（正在充电、使用电池……），不再留一大片空。
            let roomy = slotWidth >= 120 && outer.size.height >= 54
            HStack(spacing: gap) {
                ForEach(slots) { slot in
                    let reading = reading(slot)
                    Group {
                        if roomy {
                            roomyIcon(slot, reading, height: outer.size.height, width: slotWidth)
                        } else {
                            GeometryReader { geo in
                                HStack(spacing: 5) {
                                    iconRing(slot, reading, diameter: 30)
                                    iconReading(reading, size: 20, available: Double(geo.size.width) - 35)
                                    Spacer(minLength: 0)
                                }
                                .frame(width: geo.size.width, height: geo.size.height)
                            }
                            // 一格最多 84 宽，一台设备时整组在卡片里居中，不贴左边。
                            .frame(maxWidth: CGFloat(BatteryHourglass.iconSlotWidth))
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(slot.name)
                    .accessibilityValue("\(percentText(reading)) \(caption(reading))")
                    .help("\(slot.name) \(percentText(reading))")
                }
            }
            .frame(width: outer.size.width, height: outer.size.height)
        }
    }

    /// 宽敞时的一格：大环 + 大号百分比，下面一行状态，整组在格里居中。
    private func roomyIcon(_ slot: Slot, _ reading: Reading, height: CGFloat, width: CGFloat) -> some View {
        let diameter = min(46, max(32, height - 16))
        let warns = BatteryHourglass.numberWarns(level: reading.level, charging: reading.charging,
                                                 present: reading.present)
        return HStack(spacing: 10) {
            iconRing(slot, reading, diameter: diameter)
            VStack(alignment: .leading, spacing: 1) {
                iconReading(reading, size: 26, available: Double(width - diameter - 10))
                Text(roomyCaption(slot, reading))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(reading.present && reading.charging ? accent(reading)
                                     : (warns ? BatteryTheme.warningRed.swiftUI : WidgetStyle.secondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 宽敞格的状态行：这台 Mac 有 macOS 估出的剩余时间就写「还能用约 3 小时」
    /// 「约 40 分钟充满」，没有（或别的设备）写状态词。
    private func roomyCaption(_ slot: Slot, _ reading: Reading) -> String {
        if case .fixed(let kind, _) = slot, kind == .mac, reading.present, !context.isPreview {
            let power = BatteryMetrics.shared.power
            if let remaining = DesktopSystemCards.batteryRemaining(charging: reading.charging,
                                                                   onPower: reading.onPower,
                                                                   minutesToFull: power.minutesToFull,
                                                                   minutesToEmpty: power.minutesToEmpty) {
                return remaining
            }
        }
        return caption(reading)
    }

    /// 设备图标 + 外圈电量环：默认电池绿，选了颜色是主题色，报警是红（`accent`）。
    /// `emphasized`（多设备卡片）：轨道深一点，圆里铺一层淡底，图标用中号字重，
    /// 浅色深色桌面上都看得清。
    private func iconRing(_ slot: Slot, _ reading: Reading, diameter: CGFloat,
                          emphasized: Bool = false, flash: AccessoryChange? = nil) -> some View {
        let tint = reading.present ? accent(reading) : WidgetStyle.secondary
        let line = max(2, diameter * 0.08)
        let fill = ShapeMeters.cellFill(level: reading.level, present: reading.present)
        return ZStack {
            if emphasized {
                Circle()
                    .fill(WidgetStyle.primary.opacity(reading.present ? 0.10 : 0.05))
                    .padding(line)
            }
            Circle()
                .stroke(WidgetStyle.primary.opacity(emphasized ? 0.2 : 0.13), lineWidth: line)
            // 充电时电量弧下面一层慢慢呼吸的光；减弱动态效果或卡片不在屏幕上时不画。
            BatteryChargeBreath(trim: Double(fill), tint: tint, lineWidth: line, rotation: -90,
                                active: reading.present && reading.charging && !context.isPreview
                                    && ShelfVisibility.shared.cardsOnScreen)
            Circle()
                .trim(from: 0, to: CGFloat(ShapeMeters.cellFill(level: reading.level, present: reading.present)))
                .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: slot.symbol)
                .font(.system(size: diameter * (emphasized ? 0.4 : 0.42), weight: emphasized ? .medium : .regular))
                .foregroundStyle(reading.present ? WidgetStyle.primary
                                 : (emphasized ? WidgetStyle.primary.opacity(0.55) : WidgetStyle.secondary))
            AccessoryFlashRing(change: flash, lineWidth: max(1.5, line * 0.6))
        }
        .padding(line / 2)
        .frame(width: diameter, height: diameter)
        // 数值变化时圆环 0.3 秒平滑走过去；减弱动态效果时直接换。
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: reading.level)
    }

    /// 仅图标的大号百分比：放不下先去 %，再缩小（最小 13pt）。
    @ViewBuilder
    private func iconReading(_ reading: Reading, size: CGFloat, available: Double) -> some View {
        let label = BatteryStatusCell.label(level: reading.level, present: reading.present)
        let charging = reading.present && reading.charging
        let fit = BatteryHourglass.readingFit(available: available, label: label, fontSize: Double(size),
                                              charging: charging, present: reading.present)
        let font = size * CGFloat(fit.scale)
        let warns = BatteryHourglass.numberWarns(level: reading.level, charging: reading.charging,
                                                 present: reading.present)
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            if charging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: font * 0.55, weight: .bold))
                    .foregroundStyle(accent(reading))
            }
            Text(label)
                .font(.system(size: font, weight: .bold))
                .monospacedDigit()
                .rollingValue(label)
            if fit.showsSign {
                Text("%")
                    .font(.system(size: max(13, font * 0.6), weight: .bold))
                    .opacity(warns ? 1 : 0.8)
            }
        }
        .foregroundStyle(!reading.present ? WidgetStyle.secondary
                         : (warns ? BatteryTheme.warningRed.swiftUI : WidgetStyle.primary))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// One 62pt row per slot - `WidgetCatalog.verticalHeight` hands out
    /// `BatteryShelf.slotCount * 62`. Rows share the height, so accessory
    /// slots nothing fills leave the column evenly spaced rather than a gap
    /// at the bottom. A lone device gets the bigger ring the room allows.
    private var column: some View {
        let displayedSlots = layout == "multi" ? multiSlots : slots
        return VStack(spacing: 0) {
            ForEach(displayedSlots) { slot in
                let reading = reading(slot)
                let single = displayedSlots.count == 1
                VStack(spacing: 3) {
                    let shown = look(for: slot)
                    if layout == "icon" || layout == "multi" {
                        // 仅图标：电量环里是设备图标，下面是百分比。
                        iconRing(slot, reading, diameter: single ? 38 : 32, emphasized: layout == "multi",
                                 flash: layout == "multi" ? flash(slot) : nil)
                        iconReading(reading, size: single ? 16 : 14, available: 56)
                    } else if layout == ProFeatures.batteryGaugeLayout,
                              BatteryHourglass.drawsHourglass(look: shown.rawValue) {
                        hourglass(slot, reading, showsBolt: single)
                            .frame(width: single ? 22 : 18, height: single ? 32 : 28)
                        hourglassPercent(reading, size: 13)
                    } else if shown == .classic {
                        MetricProgressRing(progress: reading.present ? reading.level : 0,
                                           tint: accent(reading),
                                           track: reading.present
                                               ? accent(reading).opacity(0.18)
                                               : Color.primary.opacity(0.10),
                                           diameter: single ? 42 : 34,
                                           lineWidth: single ? 5 : 4) {
                            percent(reading, size: single ? 14 : 11)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if reading.charging { bolt }
                        }
                    } else {
                        BatteryGauge(look: shown, state: gaugeState(slot), diameter: single ? 42 : 34,
                                     center: .percent(single ? 14 : 11), isPreview: context.isPreview,
                                     theme: theme)
                    }
                    if layout != "icon" {
                        Image(systemName: slot.symbol)
                            .font(.system(size: single ? 13 : 11, weight: .regular))
                            .foregroundStyle(reading.present ? WidgetStyle.primary : WidgetStyle.secondary)
                    }
                }
                .frame(minHeight: 62, maxHeight: .infinity)
                .help(layout == "multi" ? hoverText(slot, reading)
                      : "\(slot.name) \(reading.present ? percentText(reading) : BatteryWords.absentWord(unreadable: reading.unreadable))")
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private var bolt: some View {
        Image(systemName: "bolt.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(theme.map { Color(code: $0) } ?? present)
            .padding(3)
            .background(Circle().fill(.background))
    }

    // MARK: Data

    private var present: Color { Color(hex: MetricColor.batteryPresent) }

    /// 选了颜色时的主题色（深色外观往亮里调、浅色往暗里调，见
    /// `WidgetTint.readable`），默认是 nil。
    private var theme: ColorCode? {
        BatteryTheme.color(tintStyle?.choice ?? .kindDefault, systemAccent: ColorCode.systemAccent,
                           dark: scheme == .dark)
    }

    /// 经典外观压在主题色那一截上的数字：按主题色亮度用深色或白色。
    private var themeInk: Color {
        guard let theme else { return .white }
        return WidgetTint.inkIsDark(on: theme) ? .black : .white
    }

    /// 经典圆环和图标的颜色：默认电池绿，选了颜色是主题色，低电量报警是红。
    private func accent(_ reading: Reading) -> Color {
        BatteryTheme.accent(level: reading.level, charging: reading.charging, present: reading.present,
                            theme: theme)?.swiftUI ?? present
    }

    private var layout: String { instance.config.string("layout", default: "status") }

    /// The widget's 外观, with a locked Pro 专属 look drawn as 经典; the
    /// library's preview shows the real one, as the Wi-Fi rings do.
    private var chosenLook: BatteryLook {
        ProLicenseGate.batteryLook(config: instance.config, unlocked: ProAccess.isUnlocked || context.isPreview)
    }

    /// The panda holds the Mac's battery; any other slot in that look gets
    /// the free 液态 gauge rather than a row of pandas.
    private func look(for slot: Slot) -> BatteryLook {
        let look = chosenLook
        if look == .panda, !slot.isMac { return .liquid }
        return look
    }

    /// The Mac slot also carries the adapter, Low Power Mode and the
    /// plug-in and full-charge moments; accessories have none of those.
    private func gaugeState(_ slot: Slot) -> BatteryGaugeState {
        let reading = reading(slot)
        var state = BatteryGaugeState(level: reading.level, charging: reading.charging, present: reading.present)
        if slot.isMac, !context.isPreview {
            let metrics = BatteryMetrics.shared
            state.lowPower = metrics.lowPowerMode
            state.watts = metrics.power.watts
            state.pluggedAt = metrics.pluggedAt
            state.unpluggedAt = metrics.unpluggedAt
            state.fullAt = metrics.fullAt
        }
        return state
    }

    private var devices: [BatteryDeviceKind] {
        let parsed = instance.config
            .strings("devices", default: ["mac"])
            .compactMap(BatteryDeviceKind.init(configValue:))
        // Accessories are opt-in, so anything listed here was explicitly
        // asked for: show it even when disconnected (as a dash, never an
        // invented percentage) rather than silently dropping it.
        return parsed.isEmpty ? [.mac] : parsed
    }

    /// One thing the card draws: a configured device, or a connected
    /// accessory filling one of the spare slots.
    enum Slot: Identifiable {
        case fixed(BatteryDeviceKind, source: BluetoothBattery?)
        case accessory(BluetoothBattery)
        case unavailable(id: String, name: String, symbol: String)

        var isMac: Bool {
            if case .fixed(.mac, _) = self { return true }
            return false
        }

        var id: String {
            switch self {
            case .fixed(let kind, _): "fixed.\(kind.rawValue)"
            case .accessory(let device): "bt.\(device.id)"
            case .unavailable(let id, _, _): "unavailable.\(id)"
            }
        }

        var name: String {
            switch self {
            case .fixed(.pods, let source?): source.displayName
            case .fixed(.podsCase, let source?): tr("\(source.displayName) 充电盒")
            case .fixed(let kind, _): kind.name
            case .accessory(let device): device.displayName
            case .unavailable(_, let name, _): name
            }
        }

        /// 这一格在 `AccessoryChangeTracker` 里用哪个配件 id、哪一格去找轻提示；Mac 没有。
        /// 配件不在时 id 为 nil，只找得到这一格的「已断开」。
        var flashKey: (id: String?, group: String)? {
            switch self {
            case .fixed(.mac, _):
                return nil
            case .fixed(.pods, let source):
                return (source?.id, AccessoryPresence.budsGroup)
            case .fixed(.podsCase, let source):
                return (source.map { AccessoryPresence.caseID($0.id) }, AccessoryPresence.caseGroup)
            case .fixed(.keyboard, let source):
                return (source?.id, AccessoryPresence.peripheralGroup)
            case .accessory(let device):
                let buds = device.kind.isAirPods || device.hasBuds
                return (device.id, buds ? AccessoryPresence.budsGroup : AccessoryPresence.peripheralGroup)
            case .unavailable:
                return (nil, AccessoryPresence.peripheralGroup)
            }
        }

        /// The fixed AirPods slot draws the model it is reading (Pro, Max).
        @MainActor var symbol: String {
            switch self {
            case .fixed(.pods, let source?) where source.kind.isAirPods:
                BatterySymbol.resolve(source.kind.symbol)
            case .fixed(let kind, _): BatterySymbol.resolve(kind.symbol)
            case .accessory(let device): BatterySymbol.resolve(device.kind.symbol)
            case .unavailable(_, _, let symbol): symbol
            }
        }
    }

    private var slots: [Slot] {
        let metrics = BatteryMetrics.shared
        var result: [Slot] = devices.map { kind in
            .fixed(kind, source: context.isPreview ? nil : metrics.source(of: kind))
        }
        let room = BatteryShelf.accessoryRoom(instance.config)
        guard room > 0 else { return result }
        if context.isPreview {
            // The 电量 style previews as itself; the others show what an
            // accessory slot looks like.
            if layout != "status" || devices.count > 1 {
                result.append(.accessory(BluetoothBattery(id: "preview.mouse", name: tr("妙控鼠标"),
                                                          kind: .mouse, main: 64)))
            }
            return result
        }
        // A device the card already shows in a fixed slot is not shown twice.
        let shown = Set(devices.compactMap { metrics.slotSources[$0] })
        let picks = BluetoothBatteries.tilePicks(metrics.accessories, excluding: shown, limit: room)
        return result + picks.map(Slot.accessory)
    }

    /// What a tile needs to draw one device. An absent device keeps `level` at
    /// zero - a missing accessory must never show an invented percentage.
    private struct Reading {
        var level: Double
        var charging: Bool
        var present: Bool
        /// The Mac only: on the adapter, charging or not.
        var onPower = false
        /// 连着但读不到电量：写「电量不可获取」，不写「未连接」。
        var unreadable = false
        /// 读数过期：数字照画，旁边写「数据已过期」。
        var stale = false
        /// 配件读数真正读到的时刻（系统信息那份）；nil 用采样器的时刻。
        var readAt: Date?
    }

    private func reading(_ slot: Slot) -> Reading {
        switch slot {
        case .fixed(let kind, let source):
            var result = reading(kind)
            if !context.isPreview { result.readAt = source?.readAt }
            return result
        case .accessory(let device):
            guard let level = device.level else {
                // 配件清单里的都连着；读不到电量就说读不到。
                return Reading(level: 0, charging: false, present: false, unreadable: true)
            }
            return Reading(level: Double(level) / 100, charging: device.charging, present: true,
                           stale: device.stale, readAt: device.readAt)
        case .unavailable:
            return Reading(level: 0, charging: false, present: false)
        }
    }

    private func reading(_ kind: BatteryDeviceKind) -> Reading {
        if context.isPreview {
            switch kind {
            case .mac: return Reading(level: 0.76, charging: false, present: true)
            case .pods: return Reading(level: 0.85, charging: false, present: true)
            case .podsCase: return Reading(level: 0.32, charging: true, present: true)
            case .keyboard: return Reading(level: 0.92, charging: false, present: true)
            }
        }
        guard let device = BatteryMetrics.shared.device(kind), device.present else {
            return Reading(level: 0, charging: false, present: false,
                           unreadable: BatteryMetrics.shared.device(kind)?.unreadable ?? false)
        }
        return Reading(level: device.level, charging: device.charging, present: true, onPower: device.onPower,
                       stale: device.stale)
    }

    private func caption(_ reading: Reading) -> String {
        guard reading.present else { return BatteryWords.absentWord(unreadable: reading.unreadable) }
        if reading.stale { return BatteryWords.staleWord }
        if reading.charging { return tr("正在充电") }
        // On the adapter and not charging: full, or held back. It is not
        // running on battery, whatever the old caption said.
        if reading.onPower { return reading.level >= 0.995 ? tr("已充满") : tr("已接电源") }
        return tr("使用电池")
    }

    @ViewBuilder
    private func percent(_ reading: Reading, size: CGFloat) -> some View {
        if reading.present {
            HStack(spacing: 0) {
                Text("\(Int((min(max(reading.level, 0), 1) * 100).rounded()))")
                    .font(.system(size: size, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(WidgetStyle.primary)
                    .rollingValue(Int((min(max(reading.level, 0), 1) * 100).rounded()))
                Text("%")
                    .font(.system(size: size, weight: .bold))
                    .foregroundStyle(WidgetStyle.secondary)
            }
        } else {
            Text("-")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(WidgetStyle.secondary)
        }
    }
}

extension BatteryDeviceKind {
    /// Config spells the AirPods case "case"; the service calls it `podsCase`.
    init?(configValue: String) {
        if configValue == "case" { self = .podsCase } else if let kind = BatteryDeviceKind(rawValue: configValue) {
            self = kind
        } else {
            return nil
        }
    }

    /// Spoken by the screen reader, since the gauge shows only a glyph.
    var name: String {
        switch self {
        case .mac: tr("电池")
        case .pods: "AirPods"
        case .podsCase: tr("AirPods 充电盒")
        case .keyboard: tr("键盘")
        }
    }

    var symbol: String {
        switch self {
        case .mac: "laptopcomputer"
        case .pods: "airpods"
        case .podsCase: "airpodspro.chargingcase.wireless.fill"
        case .keyboard: "keyboard"
        }
    }
}

/// SF Symbols names checked against the running system, so a name this
/// macOS does not have draws the generic radio-waves glyph rather than
/// nothing.
enum BatterySymbol {
    @MainActor private static var known: [String: Bool] = [:]

    @MainActor static func resolve(_ name: String) -> String {
        if let ok = known[name] { return ok ? name : AccessoryKind.fallbackSymbol }
        let ok = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        known[name] = ok
        return ok ? name : AccessoryKind.fallbackSymbol
    }
}

/// 电池格画的那块电池：圆角外框、正极小凸起、里面按电量填满，充电时中间一道
/// 闪电。平时是不上色的白，低于 20% 橙、10% 红；没连上是空的虚框。
struct BatteryCellShape: View {
    var fill: Double
    var tone: ShapeMeters.CellTone
    var charging: Bool
    var vertical: Bool
    /// 液态外观：电量那一截里是会晃的水，不是一块实心的颜色。
    var liquid = false
    /// 卡片在屏幕上时水才动。
    var moving = false
    /// 充电时中间画不画闪电。电量样式把闪电写在电池里的数字前面，这里不画。
    var showsBolt = true
    /// 液态外观才用：低电量模式（水变黄）和 Mac 插拔电源的时刻（水面晃一下）。
    var lowPower = false
    var pluggedAt: Date?
    var unpluggedAt: Date?
    /// 「外观 ▸ 颜色」选了颜色时的主题色：实心的一截平时换成它，液态的水交给
    /// `BatteryLiquidCell`。默认 nil，一切照旧。
    var theme: ColorCode?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color {
        if !liquid, let code = BatteryTheme.classicFill(tone: tone, theme: theme) { return Color(code: code) }
        return switch tone {
        // 液态的水平时是电池绿，实心的一截平时不上色。
        case .normal: liquid ? Color(hex: MetricColor.batteryPresent) : WidgetStyle.primary
        case .low: Color(hex: "#FF9F0A")
        case .critical: Color(hex: "#FF453A")
        case .absent: WidgetStyle.secondary
        }
    }

    var body: some View {
        GeometryReader { geo in
            let long = vertical ? geo.size.height : geo.size.width
            let short = vertical ? geo.size.width : geo.size.height
            // 尺寸算法在 Core（`BatteryStatusCell.geometry`），电量样式压在
            // 电池上的数字按同一套尺寸反色。
            let g = BatteryStatusCell.geometry(long: Double(long), short: Double(short))
            let nub = CGFloat(g.nub)
            let bodyLong = CGFloat(g.bodyLong)
            let stroke = CGFloat(g.stroke)
            let inset = CGFloat(g.inset)
            let radius = CGFloat(g.radius)
            let innerLong = CGFloat(g.innerLong)
            let innerShort = CGFloat(g.innerShort)

            let outline = RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(WidgetStyle.primary.opacity(tone == .absent ? 0.3 : 0.55),
                              style: StrokeStyle(lineWidth: stroke, dash: tone == .absent ? [2, 2] : []))
            let cap = RoundedRectangle(cornerRadius: nub / 2, style: .continuous)
                .fill(WidgetStyle.primary.opacity(tone == .absent ? 0.3 : 0.55))
            let corner = max(1, radius - inset * 0.6)

            ZStack(alignment: .topLeading) {
                if vertical {
                    cap.frame(width: short * 0.42, height: nub)
                        .offset(x: short * 0.29, y: 0)
                    outline.frame(width: short, height: bodyLong)
                        .offset(y: nub + 1)
                    levelFill(width: innerShort, height: innerLong, corner: corner, vertical: true)
                        .offset(x: inset, y: nub + 1 + inset)
                } else {
                    outline.frame(width: bodyLong, height: short)
                    cap.frame(width: nub, height: short * 0.42)
                        .offset(x: bodyLong + 1, y: short * 0.29)
                    levelFill(width: innerLong, height: innerShort, corner: corner, vertical: false)
                        .offset(x: inset, y: inset)
                }
                if charging, showsBolt {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: short * (vertical ? 0.5 : 0.55), weight: .bold))
                        .foregroundStyle(fill > 0.45 ? Color.black.opacity(0.7) : WidgetStyle.primary)
                        .frame(width: vertical ? short : bodyLong, height: vertical ? bodyLong : short)
                        .offset(y: vertical ? nub + 1 : 0)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: fill)
            .accessibilityHidden(true)
        }
    }

    /// 电量那一截：竖电池从下往上，横电池从左往右。液态时是水，竖的水位就是
    /// 电量，横的是一截装满的水，水面轻轻晃。
    @ViewBuilder
    private func levelFill(width: CGFloat, height: CGFloat, corner: CGFloat, vertical: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        if liquid {
            // 水、插拔时的晃荡和水珠、低电量的圆滴和随电量变的颜色都在
            // `BatteryLiquidCell` 里，规则在 `BatteryLiquidFX`。
            BatteryLiquidCell(fill: fill, vertical: vertical, charging: charging, present: tone != .absent,
                              lowPower: lowPower, pluggedAt: pluggedAt, unpluggedAt: unpluggedAt,
                              visible: moving, corner: corner, theme: theme)
                .frame(width: width, height: height)
        } else {
            shape.fill(tint)
                .frame(width: vertical ? width : width * fill, height: vertical ? height * fill : height)
                .frame(width: width, height: height, alignment: vertical ? .bottom : .leading)
        }
    }
}
