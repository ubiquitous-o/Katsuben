import Foundation
import GameController

/// ゲームコントローラーの操作を記録する。メインスレッドから使う。
/// 状態が変わったときだけ記録する（次の記録まで、同じ状態が続く）。
/// 時刻は起動からの秒数（映像フレームの PTS と同じホスト時計）で貯め、最後に相対化する。
/// コントローラーを複数つないでいるときは、操作したものの状態を、そのつど記録する
final class GamepadRecorder {
    /// スティックとトリガーだけが動いているあいだの、記録の間隔（秒）。ボタンは、変わるたびに記録する
    static let interval = 1.0 / 60.0
    /// スティックの遊び。これより小さい傾きは、倒していないものとして扱う（触っていなくても、わずかに値が出る）
    static let stickDeadZone = 0.12
    /// トリガーの遊び
    static let triggerDeadZone = 0.04

    private var samples: [GamepadSample] = []
    /// いちばん新しい状態。間隔を空けるために、まだ記録していないことがある
    private var latest: GamepadSample?
    private var flushScheduled = false
    private var isRunning = false
    private var observers: [NSObjectProtocol] = []
    private var attached: [GCController] = []
    /// システムの操作（ホームボタンでアプリの一覧を開く、など）に割り当てられているボタンと、元の設定。
    /// 録画が終わったら、元に戻す
    private var systemButtons: [(button: GCControllerButtonInput, state: GCControllerElement.SystemGestureState)] = []

    init() {
        // つないであるコントローラーは、はじめて尋ねたあと、少し遅れて見つかる。録画の前に尋ねておく
        _ = GCController.controllers()
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        samples = []
        latest = nil
        // ほかのアプリ（ゲームなど）が前面にあるあいだも、操作を受け取る
        GCController.shouldMonitorBackgroundEvents = true
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
                guard let controller = note.object as? GCController else { return }
                self?.attach(controller)
            },
            center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
                guard let self, let controller = note.object as? GCController else { return }
                self.attached.removeAll { $0 === controller }
                // 抜いたコントローラーのボタンが、押したままにならないようにする
                self.record(GamepadSample(t: ProcessInfo.processInfo.systemUptime))
            },
        ]
        GCController.controllers().forEach(attach)
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        for controller in attached {
            controller.extendedGamepad?.valueChangedHandler = nil
        }
        attached = []
        for (button, state) in systemButtons {
            button.preferredSystemGestureState = state
        }
        systemButtons = []
        GCController.shouldMonitorBackgroundEvents = false
        // 間隔を空けるために持っていた、最後の状態を記録する
        if let latest, samples.last.map({ !$0.hasSameState(as: latest) }) ?? true {
            samples.append(latest)
        }
    }

    /// origin（先頭フレームのホスト時刻・秒）からの相対時刻に直して返す。
    /// 何も操作していない録画では、空にする
    func finalize(origin: Double, duration: Double) -> [GamepadSample] {
        Self.finalize(samples, origin: origin, duration: duration)
    }

    static func finalize(_ samples: [GamepadSample], origin: Double, duration: Double) -> [GamepadSample] {
        var out: [GamepadSample] = []
        for sample in samples {
            var sample = sample
            sample.t -= origin
            if sample.t < 0 {
                // 録画開始より前の最後の状態を t=0 として残す（押したまま録画を始めたときのため）
                sample.t = 0
                out = [sample]
            } else if sample.t <= duration {
                out.append(sample)
            }
        }
        return out.contains { !$0.isNeutral } ? out : []
    }

    // MARK: - 記録

    private func attach(_ controller: GCController) {
        guard isRunning, !attached.contains(where: { $0 === controller }), let pad = controller.extendedGamepad else { return }
        attached.append(controller)
        controller.handlerQueue = .main
        // ホームボタンなどは、システムの操作に割り当てられていて、そのままではアプリに届かないか、遅れて届く。
        // システムの操作は生かしたまま、押したことだけを同時に受け取る
        for button in pad.allButtons where button.isBoundToSystemGesture {
            systemButtons.append((button, button.preferredSystemGestureState))
            button.preferredSystemGestureState = .alwaysReceive
        }
        pad.valueChangedHandler = { [weak self] pad, _ in
            self?.record(Self.sample(pad, time: ProcessInfo.processInfo.systemUptime))
        }
    }

    private func record(_ state: GamepadSample) {
        guard isRunning else { return }
        latest = state
        guard let last = samples.last else {
            samples.append(state)
            return
        }
        if last.hasSameState(as: state) { return }
        if last.buttons != state.buttons || state.t - last.t >= Self.interval {
            samples.append(state)
        } else if !flushScheduled {
            // スティックやトリガーは、細かく続けて変わる。間隔を空けて、そのときの状態を記録する
            flushScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.interval) { [weak self] in
                guard let self else { return }
                self.flushScheduled = false
                guard self.isRunning, let latest = self.latest, let last = self.samples.last, !last.hasSameState(as: latest) else { return }
                self.samples.append(latest)
            }
        }
    }

    /// いまの状態を読む。ボタンは、並びでの位置で記録する（buttonA は下、buttonB は右、buttonX は左、buttonY は上）
    static func sample(_ pad: GCExtendedGamepad, time: Double) -> GamepadSample {
        var buttons: GamepadButtons = []
        func add(_ button: GamepadButtons, _ pressed: Bool?) {
            if pressed == true { buttons.insert(button) }
        }
        add(.south, pad.buttonA.isPressed)
        add(.east, pad.buttonB.isPressed)
        add(.west, pad.buttonX.isPressed)
        add(.north, pad.buttonY.isPressed)
        add(.leftShoulder, pad.leftShoulder.isPressed)
        add(.rightShoulder, pad.rightShoulder.isPressed)
        add(.leftStick, pad.leftThumbstickButton?.isPressed)
        add(.rightStick, pad.rightThumbstickButton?.isPressed)
        add(.up, pad.dpad.up.isPressed)
        add(.down, pad.dpad.down.isPressed)
        add(.left, pad.dpad.left.isPressed)
        add(.right, pad.dpad.right.isPressed)
        add(.menu, pad.buttonMenu.isPressed)
        add(.options, pad.buttonOptions?.isPressed)
        add(.home, pad.buttonHome?.isPressed)
        let left = stick(x: Double(pad.leftThumbstick.xAxis.value), y: Double(pad.leftThumbstick.yAxis.value))
        let right = stick(x: Double(pad.rightThumbstick.xAxis.value), y: Double(pad.rightThumbstick.yAxis.value))
        return GamepadSample(
            t: time, buttons: buttons, lx: left.x, ly: left.y, rx: right.x, ry: right.y,
            lt: trigger(Double(pad.leftTrigger.value)), rt: trigger(Double(pad.rightTrigger.value))
        )
    }

    /// スティックの値を、遊びを除いて、小数 2 桁に丸める（記録を小さくする）
    static func stick(x: Double, y: Double) -> (x: Double, y: Double) {
        guard x.isFinite, y.isFinite, (x * x + y * y).squareRoot() >= stickDeadZone else { return (0, 0) }
        func rounded(_ value: Double) -> Double { (min(max(value, -1), 1) * 100).rounded() / 100 }
        return (rounded(x), rounded(y))
    }

    static func trigger(_ value: Double) -> Double {
        guard value.isFinite, value >= triggerDeadZone else { return 0 }
        return (min(value, 1) * 100).rounded() / 100
    }
}
