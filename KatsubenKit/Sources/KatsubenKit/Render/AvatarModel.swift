import AppKit
import CoreImage
import Foundation
@preconcurrency import Metal
import RealityKit
import simd
import VRMRealityKit

/// 3D モデルに付いている情報（名前・作者・利用条件）
public struct AvatarModelInfo: Sendable, Equatable {
    public struct Term: Sendable, Equatable, Identifiable {
        public var label: String
        public var value: String
        public var id: String { label }
    }

    public var name: String
    /// 形式の版（「VRM 1.0」など）
    public var format: String
    /// 作者・利用できる人・商用利用など、作者が定めた条件
    public var terms: [Term]
    /// 利用条件の詳しい説明がある場所
    public var links: [URL]
    /// 作者がクレジット表記を求めているモデルの、表記の文面。求めていなければ nil
    public var credit: String?

    public init(name: String, format: String, terms: [Term], links: [URL], credit: String? = nil) {
        self.name = name
        self.format = format
        self.terms = terms
        self.links = links
        self.credit = credit
    }
}

public enum AvatarModelError: LocalizedError {
    case noGraphicsDevice
    case nothingToDraw

    public var errorDescription: String? {
        switch self {
        case .noGraphicsDevice: L("この Mac では 3D モデルを描画できません。", "This Mac cannot render 3D models.")
        case .nothingToDraw: L("3D モデルに表示できる形状がありません。", "The 3D model has no geometry to show.")
        }
    }
}

/// 読み込んだ 3D モデル（VRM）。口・目・体の動きを付けて、背景が透明な絵を描く。
/// 描くのはメインスレッド（RealityKit の決まり）。注文は 1 つずつ順に片づける
public final class AvatarModel: AvatarModelSource, @unchecked Sendable {
    public let info: AvatarModelInfo
    /// モデルの寸法。映す範囲と、余白を決めるのに使う
    public let geometry: AvatarModelGeometry
    /// 腕の寸法。手もとの動きで、手を置く場所を決めるのに使う
    public let arms: AvatarArmGeometry
    private let stage: AvatarStage

    @MainActor
    public static func load(url: URL) async throws -> AvatarModel {
        try await load(data: try Data(contentsOf: url, options: .mappedIfSafe), rootDirectory: url.deletingLastPathComponent())
    }

    /// ファイルの中身から読み込む。ファイルの外にある資源は、rootDirectory から探す
    @MainActor
    static func load(data: Data, rootDirectory: URL?) async throws -> AvatarModel {
        guard let device = MTLCreateSystemDefaultDevice() else { throw AvatarModelError.noGraphicsDevice }
        // 詰め物を入れずに書き出されたファイルは、そのままでは VRMKit が読まない。直してから渡す
        let loader = try VRMEntityLoader(withData: GLBRepair.aligned(data), rootDirectory: rootDirectory, maxTextureDimension: 2048)
        let entity = try await loader.loadEntity()
        let stage = try AvatarStage(entity: entity, device: device)
        return AvatarModel(info: Self.info(of: loader.vrm), geometry: stage.geometry, arms: stage.arms, stage: stage)
    }

    private init(info: AvatarModelInfo, geometry: AvatarModelGeometry, arms: AvatarArmGeometry, stage: AvatarStage) {
        self.info = info
        self.geometry = geometry
        self.arms = arms
        self.stage = stage
    }

    public func padding(zoom: Double, width: Int, height: Int) -> (side: Int, top: Int) {
        geometry.padding(zoom: zoom, width: width, height: height)
    }

    public func padding(zoom: Double, width: Int, height: Int, hands: AvatarHandMotion?) -> (side: Int, top: Int) {
        geometry.padding(zoom: zoom, width: width, height: height, reach: hands?.reach ?? 0)
    }

    public func render(_ request: AvatarModelRequest, completion: @escaping @Sendable (CIImage?) -> Void) {
        let stage = stage
        DispatchQueue.main.async {
            MainActor.assumeIsolated { stage.enqueue(request, completion: completion) }
        }
    }

    // MARK: 利用条件

    private static func info(of vrm: VRM) -> AvatarModelInfo {
        var terms: [AvatarModelInfo.Term] = []
        var links: [URL] = []
        func add(_ label: String, _ value: String?) {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return }
            terms.append(.init(label: label, value: value))
        }
        func link(_ text: String?) {
            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
                  !links.contains(url)
            else { return }
            links.append(url)
        }
        let allowed = L("可", "Allowed")
        let denied = L("不可", "Not Allowed")
        func flag(_ value: Bool?) -> String? { value.map { $0 ? allowed : denied } }

        let name: String
        let format: String
        var credit: String?
        /// 表記の文面。「名前 by 作者 / ライセンス」の形
        func creditText(name: String, author: String?, license: String?) -> String {
            let parts = [name, author.map { "by \($0)" }].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let head = parts.joined(separator: " ")
            guard let license = license?.trimmingCharacters(in: .whitespacesAndNewlines), !license.isEmpty else { return head }
            return head.isEmpty ? license : "\(head) / \(license)"
        }
        switch vrm {
        case .v1(let model):
            let meta = model.meta
            name = meta.name
            format = "VRM \(model.specVersion)"
            add(L("作者", "Author"), meta.authors.joined(separator: ", "))
            add(L("著作権", "Copyright"), meta.copyrightInformation)
            add(L("アバターとして使用できる人", "Who May Use as Avatar"), meta.avatarPermission.map {
                switch $0 {
                case .onlyAuthor: L("作者のみ", "Author Only")
                case .onlySeparatelyLicensedPerson: L("許可された人のみ", "Licensed Persons Only")
                case .everyone: L("全員", "Everyone")
                }
            })
            add(L("商用利用", "Commercial Use"), meta.commercialUsage.map {
                switch $0 {
                case .personalNonProfit: L("個人の非営利のみ", "Personal Non-Profit Only")
                case .personalProfit: L("個人の営利まで", "Personal Profit Allowed")
                case .corporation: L("法人も可", "Corporations Allowed")
                }
            })
            add(L("クレジット表記", "Credit"), meta.creditNotation.map {
                switch $0 {
                case .required: L("必要", "Required")
                case .unnecessary: L("不要", "Not Required")
                }
            })
            add(L("暴力表現", "Violent Content"), flag(meta.allowExcessivelyViolentUsage))
            add(L("性的表現", "Sexual Content"), flag(meta.allowExcessivelySexualUsage))
            add(L("政治・宗教での使用", "Political or Religious Use"), flag(meta.allowPoliticalOrReligiousUsage))
            add(L("反社会的・憎悪表現での使用", "Antisocial or Hate Use"), flag(meta.allowAntisocialOrHateUsage))
            add(L("再配布", "Redistribution"), flag(meta.allowRedistribution))
            add(L("改変", "Modification"), meta.modification.map {
                switch $0 {
                case .prohibited: denied
                case .allowModification: allowed
                case .allowModificationRedistribution: L("可（改変後の再配布も可）", "Allowed (Including Redistribution)")
                }
            })
            link(meta.licenseUrl)
            link(meta.otherLicenseUrl)
            if meta.creditNotation == .required {
                // VRM Public License は、作者と、ライセンスの場所を示すことを求めている
                let license = meta.licenseUrl == "https://vrm.dev/licenses/1.0/" ? "VRM Public License 1.0 (https://vrm.dev/licenses/1.0/)" : meta.licenseUrl
                let author = meta.authors.joined(separator: ", ")
                credit = creditText(name: meta.name, author: author.isEmpty ? meta.copyrightInformation : author, license: license)
            }
        case .v0(let model):
            let meta = model.meta
            name = meta.title ?? ""
            format = "VRM 0.x"
            // VRM 0.x の条件は決まった英語の値で入っている。知っている値は表示言語に合わせ、ほかはそのまま出す
            func usage(_ value: String?) -> String? {
                switch value?.lowercased() {
                case "allow": allowed
                case "disallow": denied
                default: value
                }
            }
            add(L("作者", "Author"), meta.author)
            add(L("アバターとして使用できる人", "Who May Use as Avatar"), {
                switch meta.allowedUserName?.lowercased() {
                case "onlyauthor": L("作者のみ", "Author Only")
                case "explicitlylicensedperson": L("許可された人のみ", "Licensed Persons Only")
                case "everyone": L("全員", "Everyone")
                default: meta.allowedUserName
                }
            }())
            add(L("商用利用", "Commercial Use"), usage(meta.commercialUsage))
            add(L("暴力表現", "Violent Content"), usage(meta.violentUsage))
            add(L("性的表現", "Sexual Content"), usage(meta.sexualUsage))
            add(L("ライセンス", "License"), meta.licenseName)
            link(meta.otherPermissionUrl)
            link(meta.otherLicenseUrl)
            // 作者の表示が条件になっているライセンス（CC BY の仲間）
            if let license = meta.licenseName, license.uppercased().hasPrefix("CC_BY") {
                credit = creditText(name: meta.title ?? "", author: meta.author, license: license.replacingOccurrences(of: "_", with: " "))
            }
        }
        return AvatarModelInfo(name: name.trimmingCharacters(in: .whitespacesAndNewlines), format: format, terms: terms, links: links, credit: credit)
    }
}

// MARK: - 描く場所

/// 3D モデルを置いて、カメラと光を当てて描く場所
@MainActor
private final class AvatarStage {
    private struct Job {
        var request: AvatarModelRequest
        var completion: @Sendable (CIImage?) -> Void
    }

    /// ボーンの、読み込んだときの向き。動きは、この向きからの回転として毎回付け直す
    private struct Rest {
        var entity: Entity
        var local: simd_quatf
        /// 親の、世界での向き
        var parent: simd_quatf
    }

    private let entity: VRMEntity
    private let renderer: RealityRenderer
    /// モデルから見た、光の来る向き
    private let toLight: SIMD3<Float>
    private let light = Entity()
    /// いま当てているライトの明るさ（1 が標準）
    private var lightLevel: Float = 1
    /// 標準の明るさのときの、まわりの明るさと、光の強さ
    private static let ambient: Float = 0.12
    private static let lightIntensity: Float = 1000
    private let camera = PerspectiveCamera()
    private let device: any MTLDevice
    private let commands: any MTLCommandQueue
    private var target: (any MTLTexture)?

    private var rest: [HumanoidBone: Rest] = [:]
    private let expressions: Set<ExpressionKey>
    /// モデルの前・上・左（読み込んだままの座標で）
    private let front: SIMD3<Float>
    private let up = SIMD3<Float>(0, 1, 0)
    private let side: SIMD3<Float>
    /// 腕を下ろす回転の軸と角度（世界で）。T 字に広げた腕を、体の横へ
    private var armAxis: [HumanoidBone: SIMD3<Float>] = [:]
    private var armAngle: [HumanoidBone: Float] = [:]
    /// 腕とひじから先の、読み込んだときの向き（世界で）。カメラ映像の腕の向きに合わせるのに使う
    private var armDirection: [HumanoidBone: SIMD3<Float>] = [:]
    /// 左右の肩の間隔
    private var shoulderWidth: Float = 0
    /// 腕が体のどちら側にあるか（side の向きなら +1、逆なら -1）
    private var armSide: [HumanoidBone: Float] = [:]
    /// ひじを前へ曲げる回転の軸（世界で）
    private var elbowAxis: [HumanoidBone: SIMD3<Float>] = [:]
    /// 腰の、もとの位置（親の座標で）
    private var hipsRest: SIMD3<Float>?
    /// ももとすねの長さ。ひざを曲げたときに、腰をどれだけ下げるかを決める
    private var legLength: [HumanoidBone: Float] = [:]

    /// 体のアニメーションを写す骨
    private struct GestureBone {
        var bone: AvatarMotionBone
        var humanoid: HumanoidBone
        /// このモデルに無い親の骨（近い順）。その回転は、この骨に重ねる
        var folded: [AvatarMotionBone]
        /// 腕を T 字に広げる回転（世界で）。腕を下げた姿勢で作られたモデルのため
        var correction: simd_quatf?
        /// 声に合わせた動きでも動かす骨か。そうでない骨（肩・指・つま先）は、毎回もとの向きに戻してから写す
        var isProcedural: Bool
    }
    private var gestureBones: [GestureBone] = []
    /// 指の骨があるか（左・右）。無い側は、手もとの動きで、手首を大きめに動かす
    private var fingered = (left: false, right: false)
    /// 小道具（キーボード・ゲームコントローラー）。使うときに作る
    private var props: [AvatarActivity: Entity] = [:]
    /// 小道具の部品と、その色（ライトの明るさが標準のときの色）
    private var propParts: [(part: ModelEntity, color: SIMD3<Float>)] = []

    // 体の寸法（映す範囲を決めるのに使う）
    private let floor: Float
    private let top: Float
    private let hips: Float
    private let chest: Float
    private let neck: Float
    private let centerX: Float
    /// 映す範囲と余白を決める寸法
    let geometry: AvatarModelGeometry
    /// 腕の寸法
    let arms: AvatarArmGeometry

    private var jobs: [Job] = []
    private var busy = false
    private var lastTime: Double?

    private static let fieldOfView: Float = 14

    init(entity: VRMEntity, device: any MTLDevice) throws {
        guard let commands = device.makeCommandQueue() else { throw AvatarModelError.noGraphicsDevice }
        self.entity = entity
        self.device = device
        self.commands = commands
        entity.isAutomaticUpdateEnabled = false
        entity.transform = .identity

        let bounds = entity.visualBounds(relativeTo: nil)
        guard bounds.extents.max() > 0, bounds.extents.y.isFinite else { throw AvatarModelError.nothingToDraw }
        front = simd_normalize(entity.frontDirection)
        side = simd_normalize(simd_cross(up, front))
        let floor = bounds.min.y
        let height = bounds.max.y - floor
        self.floor = floor
        top = bounds.max.y
        func y(_ bones: [HumanoidBone], fallback: Float) -> Float {
            for bone in bones {
                if let node = entity.humanoid.node(for: bone) { return node.position(relativeTo: nil).y }
            }
            return floor + height * fallback
        }
        hips = y([.hips], fallback: 0.52)
        chest = y([.upperChest, .chest, .spine], fallback: 0.68)
        neck = y([.neck, .head], fallback: 0.82)
        centerX = entity.humanoid.node(for: .hips)?.position(relativeTo: nil).x ?? bounds.center.x
        expressions = Set(entity.availableExpressions.map(\.key))

        // 動かすボーンの、もとの向きを覚える
        let moving: [HumanoidBone] = [
            .hips, .spine, .chest, .upperChest, .neck, .head,
            .leftUpperArm, .rightUpperArm, .leftLowerArm, .rightLowerArm, .leftHand, .rightHand,
            .leftUpperLeg, .rightUpperLeg, .leftLowerLeg, .rightLowerLeg, .leftFoot, .rightFoot,
        ]
        let gestured = AvatarMotionBone.allCases.compactMap { HumanoidBone(rawValue: $0.rawValue) }
        for bone in moving + gestured where rest[bone] == nil {
            guard let node = entity.humanoid.node(for: bone) else { continue }
            rest[bone] = Rest(entity: node, local: node.orientation, parent: node.parent?.orientation(relativeTo: nil) ?? simd_quatf(angle: 0, axis: up))
        }
        // 腕は、いま伸びている向きから真下へ向けて回す。モデルの向きや左右の決め方に頼らない
        for (upper, lower) in [(HumanoidBone.leftUpperArm, HumanoidBone.leftLowerArm), (.rightUpperArm, .rightLowerArm)] {
            guard let a = entity.humanoid.node(for: upper)?.position(relativeTo: nil),
                  let b = entity.humanoid.node(for: lower)?.position(relativeTo: nil),
                  simd_length(b - a) > 0.0001
            else { continue }
            let direction = simd_normalize(b - a)
            armDirection[upper] = direction
            let hand: HumanoidBone = lower == .leftLowerArm ? .leftHand : .rightHand
            if let c = entity.humanoid.node(for: hand)?.position(relativeTo: nil), simd_length(c - b) > 0.0001 {
                armDirection[lower] = simd_normalize(c - b)
            }
            let down = SIMD3<Float>(0, -1, 0)
            // もう下がっている腕（A 字の姿勢のモデル）は、足りないぶんだけ回す
            let current = acos(min(max(simd_dot(direction, down), -1), 1))
            let wanted: Float = 0.30
            // 真下を向いた腕では向きから軸を決められないので、前後の向きを軸にする
            var axis = simd_cross(direction, down)
            if simd_length(axis) <= 0.0001 { axis = simd_cross(side, down) * (simd_dot(direction, side) < 0 ? -1 : 1) }
            armAxis[upper] = simd_normalize(axis)
            armAngle[upper] = max(current - wanted, 0)
            armSide[upper] = simd_dot(a - SIMD3<Float>(centerX, a.y, a.z), side) < 0 ? -1 : 1
            let bend = simd_cross(direction, front)
            if simd_length(bend) > 0.0001 { elbowAxis[lower] = simd_normalize(bend) }
        }
        if let a = entity.humanoid.node(for: .leftUpperArm)?.position(relativeTo: nil),
           let b = entity.humanoid.node(for: .rightUpperArm)?.position(relativeTo: nil) {
            shoulderWidth = simd_length(a - b)
        }
        // どこまで届くかを測る。表示範囲の外に足す余白は、ここから決める。
        // まず、読み込んだときの姿勢での端（体・髪・耳・尾）。向きを変えると、奥行きも横に出る
        var reachSide = max(bounds.max.x - centerX, centerX - bounds.min.x, abs(bounds.max.z), abs(bounds.min.z))
        var reachTop = bounds.max.y
        // 腕の寸法（左右の平均）。手もとの動きで使う
        var upperArm: [Float] = [], lowerArm: [Float] = [], handLength: [Float] = []
        for (upper, lower, hand) in [(HumanoidBone.leftUpperArm, HumanoidBone.leftLowerArm, HumanoidBone.leftHand), (.rightUpperArm, .rightLowerArm, .rightHand)] {
            guard let a = entity.humanoid.node(for: upper)?.position(relativeTo: nil),
                  let b = entity.humanoid.node(for: lower)?.position(relativeTo: nil)
            else { continue }
            let c = entity.humanoid.node(for: hand)?.position(relativeTo: nil) ?? b
            let arm = simd_length(b - a) + simd_length(c - b)
            // 手首から先（手のひら・指・手袋）の長さ。読み込んだときの姿勢で、手首より外に出ている分。
            // 腕を下げた姿勢のモデルでは測れないので、腕の長さからの見積もりを下限にする
            let extent = a.x >= centerX ? bounds.max.x - centerX : centerX - bounds.min.x
            let tip = max(extent - abs(c.x - centerX), arm * 0.35)
            // 腕を真横・真上に伸ばしたときの指先
            reachSide = max(reachSide, abs(a.x - centerX) + arm + tip)
            reachTop = max(reachTop, a.y + arm + tip)
            upperArm.append(simd_length(b - a))
            lowerArm.append(simd_length(c - b))
            // 手の長さは、中指の骨をたどって測る（先の骨の長さは、その手前と同じとみなす）。指の骨が無ければ、上の見積もり
            let middle: [HumanoidBone] = hand == .leftHand
                ? [.leftMiddleProximal, .leftMiddleIntermediate, .leftMiddleDistal]
                : [.rightMiddleProximal, .rightMiddleIntermediate, .rightMiddleDistal]
            let joints = middle.compactMap { entity.humanoid.node(for: $0)?.position(relativeTo: nil) }
            if joints.count == middle.count, entity.humanoid.node(for: hand) != nil {
                handLength.append(simd_length(joints[0] - c) + simd_length(joints[1] - joints[0]) + simd_length(joints[2] - joints[1]) * 2)
            } else {
                handLength.append(tip)
            }
        }
        func average(_ values: [Float]) -> Float { values.isEmpty ? 0 : values.reduce(0, +) / Float(values.count) }
        // 測れなかった所があれば、人の体のおおよその寸法を、身長に合わせて使う
        var measured = AvatarArmGeometry(shoulder: shoulderWidth / 2, upper: average(upperArm), lower: average(lowerArm), hand: average(handLength))
        if measured.isMeasured {
            // 体の前面の位置。体が厚いモデルで、手と小道具を体の前に出すために測る
            if let a = entity.humanoid.node(for: .leftUpperArm)?.position(relativeTo: nil),
               let b = entity.humanoid.node(for: .rightUpperArm)?.position(relativeTo: nil) {
                let arm = measured.upper + measured.lower
                measured.front = Self.bodyFront(
                    of: entity, center: (a + b) / 2, side: side, up: up, front: front,
                    halfWidth: measured.shoulder * 0.95, bottom: -(arm + measured.hand), top: arm * 0.2, tolerance: height * 0.08
                )
            }
            measured.body = max(top - hips, 0)
            arms = measured.resolved
            // 体の前に出した小道具が、表示範囲の外の余白に収まるように
            let ahead = arms.front.depths.max() ?? 0
            if ahead > 0 { reachSide = max(reachSide, ahead + arms.propUnit * AvatarHandMotion.keyboardSize * 1.2) }
        } else {
            let scale = height / 1.6
            let standard = AvatarArmGeometry.standard
            arms = AvatarArmGeometry(shoulder: standard.shoulder * scale, upper: standard.upper * scale, lower: standard.lower * scale, hand: standard.hand * scale)
        }
        // 体のゆれ、弾み、髪や服のゆれのぶんの、ゆとり
        var measuredGeometry = AvatarModelGeometry(
            floor: floor, top: top, hips: hips, chest: chest, neck: neck,
            reachSide: reachSide * 1.08 + height * 0.05,
            reachTop: top + (reachTop - top) * 1.08 + height * 0.06
        )
        // 左右の肩のまんなかが、体の中心からどれだけ離れているか（小道具の届く距離は、肩のまんなかから測ってある）
        if let a = entity.humanoid.node(for: .leftUpperArm)?.position(relativeTo: nil),
           let b = entity.humanoid.node(for: .rightUpperArm)?.position(relativeTo: nil) {
            let middle = (a + b) / 2
            let away = simd_length(SIMD2(middle.x - centerX, middle.z))
            if away.isFinite { measuredGeometry.handsOrigin = away }
        }
        geometry = measuredGeometry

        // 足の長さ
        if let node = entity.humanoid.node(for: .hips) { hipsRest = node.position }
        for (upper, lower, foot) in [(HumanoidBone.leftUpperLeg, HumanoidBone.leftLowerLeg, HumanoidBone.leftFoot), (.rightUpperLeg, .rightLowerLeg, .rightFoot)] {
            guard let a = entity.humanoid.node(for: upper)?.position(relativeTo: nil),
                  let b = entity.humanoid.node(for: lower)?.position(relativeTo: nil),
                  let c = entity.humanoid.node(for: foot)?.position(relativeTo: nil)
            else { continue }
            legLength[upper] = simd_length(b - a)
            legLength[lower] = simd_length(c - b)
        }

        renderer = try RealityRenderer()
        renderer.entities.append(entity)
        renderer.entities.append(camera)
        renderer.activeCamera = camera
        // トーンマッピングは入れたまま（RealityKit の既定）。VRMKit の材質はそれを前提に色を合わせてある。
        // 切ると、陰影を付けない材質（VRM 0.x の UnlitTexture など）だけ色が白く飛ぶ
        renderer.cameraSettings.antialiasing = .multisample4X
        renderer.cameraSettings.colorBackground = .color(CGColor(red: 0, green: 0, blue: 0, alpha: 0))
        camera.camera.near = 0.05
        camera.camera.far = 200
        camera.camera.fieldOfViewInDegrees = Self.fieldOfView
        camera.camera.fieldOfViewOrientation = .vertical

        // 光は、正面の少し上・少し横から。顔に影が落ちすぎない向き
        toLight = simd_normalize(front + up * 0.35 + side * 0.3)
        entity.setMToonLighting(direction: toLight, color: SIMD3(1, 1, 1), ambient: SIMD3(repeating: Self.ambient))
        // MToon でない材質（RealityKit が自分で陰影を付けるもの）のための光
        light.components.set(DirectionalLightComponent(color: .white, intensity: Self.lightIntensity))
        let center = SIMD3<Float>(centerX, floor + height * 0.6, 0)
        light.look(at: center, from: center + toLight * 5, relativeTo: nil)
        renderer.entities.append(light)

        // 体のアニメーションを写す骨。アニメーションは、腕を T 字に広げた姿勢からの回転で持っている
        for bone in AvatarMotionBone.allCases {
            guard let humanoid = HumanoidBone(rawValue: bone.rawValue), rest[humanoid] != nil else { continue }
            var folded: [AvatarMotionBone] = []
            var parent = bone.parent
            while let p = parent, HumanoidBone(rawValue: p.rawValue).flatMap({ rest[$0] }) == nil {
                folded.append(p)
                parent = p.parent
            }
            var correction: simd_quatf?
            if let direction = armDirection[humanoid], bone == .leftUpperArm || bone == .rightUpperArm {
                let flat = side * (armSide[humanoid] ?? (bone == .leftUpperArm ? 1 : -1))
                if simd_dot(direction, flat) < 0.99 { correction = simd_quatf(from: direction, to: flat) }
            }
            gestureBones.append(GestureBone(bone: bone, humanoid: humanoid, folded: folded, correction: correction, isProcedural: moving.contains(humanoid)))
            // 親指だけのモデルは、指が無いものとして扱う（打鍵は、ほかの 4 本の指で見せるので）
            if bone.isFinger, !bone.rawValue.contains("Thumb") {
                if bone.isLeft == true { fingered.left = true } else { fingered.right = true }
            }
        }
    }

    /// 体の前面の位置を、形の頂点から測る。center（両肩のまんなか）から見て、横が halfWidth の内側（腕を除く）の頂点について、
    /// 高さ bottom...top を区切り、区切りごとに、いちばん前の位置を取る。読み込んだときの姿勢で測る。
    /// 頂点の位置を確かめられない形があれば、測らない（.none）
    private static func bodyFront(
        of entity: Entity, center: SIMD3<Float>, side: SIMD3<Float>, up: SIMD3<Float>, front: SIMD3<Float>,
        halfWidth: Float, bottom: Float, top: Float, tolerance: Float
    ) -> AvatarBodyFront {
        let count = 32
        let step = (top - bottom) / Float(count)
        guard step.isFinite, step > 1e-5, halfWidth.isFinite, halfWidth > 0 else { return .none }
        var depths = [Float](repeating: 0, count: count)
        var stack: [Entity] = [entity]
        while let item = stack.popLast() {
            stack.append(contentsOf: item.children)
            guard let model = item.components[ModelComponent.self] else { continue }
            let contents = model.mesh.contents
            var points: [SIMD3<Float>] = []
            for instance in contents.instances {
                guard let shape = contents.models.first(where: { $0.id == instance.model }) else { continue }
                let placed = instance.transform
                for part in shape.parts {
                    for p in part.positions.elements {
                        let q = placed * SIMD4(p, 1)
                        points.append(SIMD3(q.x, q.y, q.z))
                    }
                }
            }
            guard !points.isEmpty else { continue }
            // 頂点の位置の決まり方は 2 通り：その部品の位置と向きを掛ける（骨に付かない形）か、そのまま（骨に付く形）。
            // 部品の見た目の範囲に合うほうを使う
            let world = item.transformMatrix(relativeTo: nil)
            var low = [SIMD3<Float>](repeating: SIMD3(repeating: .greatestFiniteMagnitude), count: 2)
            var high = [SIMD3<Float>](repeating: SIMD3(repeating: -.greatestFiniteMagnitude), count: 2)
            for p in points {
                let q = world * SIMD4(p, 1)
                let moved = SIMD3(q.x, q.y, q.z)
                low[0] = simd_min(low[0], moved)
                high[0] = simd_max(high[0], moved)
                low[1] = simd_min(low[1], p)
                high[1] = simd_max(high[1], p)
            }
            let seen = item.visualBounds(recursive: false, relativeTo: nil)
            let errors = (0..<2).map { max(simd_reduce_max(simd_abs(low[$0] - seen.min)), simd_reduce_max(simd_abs(high[$0] - seen.max))) }
            let moved = errors[0] <= errors[1]
            guard let error = errors.min(), error.isFinite, error <= tolerance else { return .none }
            for p in points {
                var position = p
                if moved {
                    let q = world * SIMD4(p, 1)
                    position = SIMD3(q.x, q.y, q.z)
                }
                let offset = position - center
                guard abs(simd_dot(offset, side)) <= halfWidth else { continue }
                let slot = ((simd_dot(offset, up) - bottom) / step).rounded(.down)
                guard slot >= 0, slot < Float(count) else { continue }
                depths[Int(slot)] = max(depths[Int(slot)], simd_dot(offset, front))
            }
        }
        // 面の大きい形では、頂点の無い区切りができる。上下の区切りの値から埋める
        var filled: Int?
        for i in 0..<count where depths[i] > 0 {
            if let from = filled, i - from > 1 {
                for j in (from + 1)..<i {
                    depths[j] = depths[from] + (depths[i] - depths[from]) * Float(j - from) / Float(i - from)
                }
            }
            filled = i
        }
        return AvatarBodyFront(bottom: bottom, step: step, depths: depths)
    }

    func enqueue(_ request: AvatarModelRequest, completion: @escaping @Sendable (CIImage?) -> Void) {
        jobs.append(Job(request: request, completion: completion))
        next()
    }

    /// たまっている注文を、1 つずつ片づける。描いているあいだは、次を始めない（描く先を 1 枚で済ませるため）
    private func next() {
        guard !busy, !jobs.isEmpty else { return }
        let job = jobs.removeFirst()
        busy = true
        do {
            try draw(job.request) { [weak self] image in
                job.completion(image)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.busy = false
                        self?.next()
                    }
                }
            }
        } catch {
            job.completion(nil)
            busy = false
            next()
        }
    }

    // MARK: 姿勢

    /// 世界での回転 turn を、ボーンのもとの向きに重ねる
    private func turn(_ bone: HumanoidBone, by turn: simd_quatf) {
        guard let rest = rest[bone] else { return }
        rest.entity.orientation = rest.parent.inverse * turn * rest.parent * rest.local
    }

    /// 体のアニメーションの姿勢を、いまの姿勢に重ねる。gesture.weight のぶんだけ、アニメーションの姿勢に寄せる
    private func apply(_ gesture: AvatarMotionPose?) {
        let weight = min(max(gesture?.weight ?? 0, 0), 1)
        for item in gestureBones {
            guard let rest = rest[item.humanoid] else { continue }
            if !item.isProcedural { rest.entity.orientation = rest.local }
            guard let gesture, weight > 0 else { continue }
            var turn = gesture.rotation(item.bone)
            for missing in item.folded { turn = gesture.rotation(missing) * turn }
            rest.entity.orientation = simd_slerp(rest.entity.orientation, orientation(of: item, rest: rest, turn: turn), weight)
        }
        if let gesture, weight > 0, let hipsRest, let rest = rest[.hips] {
            let offset = (side * gesture.hips.x + up * gesture.hips.y + front * gesture.hips.z) * (hips - floor)
            let target = hipsRest + rest.parent.inverse.act(offset)
            rest.entity.position += (target - rest.entity.position) * weight
        }
    }

    /// 体の向き（左・上・前）で表した回転 turn を付けたときの、骨の向き（親の座標で）
    private func orientation(of item: GestureBone, rest: Rest, turn: simd_quatf) -> simd_quatf {
        // 回転の軸を、体の向きからモデルの座標に直す
        let axis = side * turn.imag.x + up * turn.imag.y + front * turn.imag.z
        var world = simd_quatf(ix: axis.x, iy: axis.y, iz: axis.z, r: turn.real)
        if let correction = item.correction { world = world * correction }
        return rest.parent.inverse * world * rest.parent * rest.local
    }

    /// 手もとの姿勢を、腕・手・指に写す。ほかの動き（体のアニメーション、カメラ映像の腕）より優先する
    private func apply(hands: AvatarHandsPose?) {
        guard let hands else { return }
        for item in gestureBones where item.bone.isArm {
            guard let rest = rest[item.humanoid] else { continue }
            var turn = hands.pose.rotation(item.bone)
            // 指の骨が無い側は、手首で打つ・握る動きを見せる
            if item.bone == .leftHand, !fingered.left { turn = hands.bareLeftHand }
            if item.bone == .rightHand, !fingered.right { turn = hands.bareRightHand }
            for missing in item.folded where missing.isArm { turn = hands.pose.rotation(missing) * turn }
            let q = turn.vector
            guard q.x.isFinite, q.y.isFinite, q.z.isFinite, q.w.isFinite, simd_length(q) > 0.5 else { continue }
            rest.entity.orientation = orientation(of: item, rest: rest, turn: simd_normalize(turn))
        }
    }

    // MARK: 小道具

    /// 箱をまとめた形。center と size は、箱のまんなかと大きさ
    private static func mesh(boxes: [(center: SIMD3<Float>, size: SIMD3<Float>)]) -> MeshResource? {
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], indices: [UInt32] = []
        for box in boxes {
            let a = box.center - box.size / 2, b = box.center + box.size / 2
            // 面ごとに、外から見て反時計回りの 4 点
            let faces: [(SIMD3<Float>, [SIMD3<Float>])] = [
                (SIMD3(1, 0, 0), [SIMD3(b.x, a.y, a.z), SIMD3(b.x, b.y, a.z), SIMD3(b.x, b.y, b.z), SIMD3(b.x, a.y, b.z)]),
                (SIMD3(-1, 0, 0), [SIMD3(a.x, a.y, a.z), SIMD3(a.x, a.y, b.z), SIMD3(a.x, b.y, b.z), SIMD3(a.x, b.y, a.z)]),
                (SIMD3(0, 1, 0), [SIMD3(a.x, b.y, a.z), SIMD3(a.x, b.y, b.z), SIMD3(b.x, b.y, b.z), SIMD3(b.x, b.y, a.z)]),
                (SIMD3(0, -1, 0), [SIMD3(a.x, a.y, a.z), SIMD3(b.x, a.y, a.z), SIMD3(b.x, a.y, b.z), SIMD3(a.x, a.y, b.z)]),
                (SIMD3(0, 0, 1), [SIMD3(a.x, a.y, b.z), SIMD3(b.x, a.y, b.z), SIMD3(b.x, b.y, b.z), SIMD3(a.x, b.y, b.z)]),
                (SIMD3(0, 0, -1), [SIMD3(a.x, a.y, a.z), SIMD3(a.x, b.y, a.z), SIMD3(b.x, b.y, a.z), SIMD3(b.x, a.y, a.z)]),
            ]
            for (normal, corners) in faces {
                let first = UInt32(positions.count)
                positions += corners
                normals += [SIMD3<Float>](repeating: normal, count: 4)
                indices += [first, first + 1, first + 2, first, first + 2, first + 3]
            }
        }
        guard !positions.isEmpty else { return nil }
        var descriptor = MeshDescriptor(name: "boxes")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.normals = MeshBuffers.Normals(normals)
        descriptor.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [descriptor])
    }

    /// 小道具の部品を足す。色は、陰影を付けずにそのまま出す（アニメ調のモデルに合わせる）。ライトの明るさには合わせる
    @discardableResult
    private func addPart(_ mesh: MeshResource, to root: Entity, color: SIMD3<Float>, at position: SIMD3<Float> = .zero, turned: simd_quatf? = nil) -> ModelEntity {
        let part = ModelEntity(mesh: mesh, materials: [propMaterial(color)])
        part.position = position
        if let turned { part.orientation = turned }
        root.addChild(part)
        propParts.append((part, color))
        return part
    }

    private func propMaterial(_ color: SIMD3<Float>) -> UnlitMaterial {
        let c = simd_clamp(color * lightLevel, SIMD3(repeating: 0), SIMD3(repeating: 1))
        return UnlitMaterial(color: NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
    }

    /// キーボード。大きさは、手の長さを 1 として作る。x は体の左、y はキーの面の向き、z は奥。台の上の面が y = 0
    private func makeKeyboard() -> Entity {
        let root = Entity()
        let width: Float = 2.1, depth: Float = 0.76, thick: Float = 0.07
        addPart(.generateBox(width: width, height: thick, depth: depth, cornerRadius: 0.025), to: root, color: SIMD3(0.16, 0.18, 0.21), at: SIMD3(0, -thick / 2, 0))
        // キー。段ごとの、キーの幅（ふつうのキーを 1 として）。奥の段から手前の段へ、打つ人の左から右へ
        let rows: [[Float]] = [
            [Float](repeating: 1, count: 13) + [2],
            [1.5] + [Float](repeating: 1, count: 12) + [1.5],
            [1.75] + [Float](repeating: 1, count: 11) + [2.25],
            [2.25] + [Float](repeating: 1, count: 10) + [2.75],
            [1.25, 1.25, 1.25, 6.25, 1.25, 1.25, 1.25, 1.25],
        ]
        let across = width - 0.1, pitch = across / 15, row = (depth - 0.08) / Float(rows.count)
        let gap: Float = 0.024, tall: Float = 0.04
        var sides: [(center: SIMD3<Float>, size: SIMD3<Float>)] = [], tops: [(center: SIMD3<Float>, size: SIMD3<Float>)] = []
        for (r, keys) in rows.enumerated() {
            let z = (Float(rows.count - 1) / 2 - Float(r)) * row
            var x = across / 2
            for key in keys {
                let w = key * pitch
                let center = x - w / 2
                x -= w
                sides.append((SIMD3(center, tall / 2, z), SIMD3(w - gap, tall, row - gap)))
                tops.append((SIMD3(center, tall + 0.003, z), SIMD3(w - gap - 0.028, 0.006, row - gap - 0.028)))
            }
        }
        if let mesh = Self.mesh(boxes: sides) { addPart(mesh, to: root, color: SIMD3(0.56, 0.6, 0.66)) }
        if let mesh = Self.mesh(boxes: tops) { addPart(mesh, to: root, color: SIMD3(0.93, 0.94, 0.96)) }
        return root
    }

    /// ゲームコントローラー。大きさは、手の長さを 1 として作る。x は体の左、y はボタンのある面の向き、z は奥（トリガーの側）
    private func makeController() -> Entity {
        let root = Entity()
        let body = SIMD3<Float>(0.9, 0.91, 0.93), dark = SIMD3<Float>(0.19, 0.21, 0.25), accent = SIMD3<Float>(0.96, 0.5, 0.28)
        func tilt(_ degrees: Float, _ axis: SIMD3<Float>) -> simd_quatf { simd_quatf(angle: degrees * .pi / 180, axis: axis) }
        addPart(.generateBox(width: 0.92, height: 0.2, depth: 0.44, cornerRadius: 0.09), to: root, color: body)
        for sign: Float in [1, -1] {
            // 持ち手：手前へ、下へ、少し外へ開いて伸びる。手で隠れる長さにする
            let turned = tilt(-12 * sign, SIMD3(0, 1, 0)) * tilt(-28, SIMD3(1, 0, 0))
            addPart(.generateBox(width: 0.25, height: 0.23, depth: 0.44, cornerRadius: 0.11), to: root, color: body, at: SIMD3(0.35 * sign, -0.092, -0.26), turned: turned)
            // 奥の縁のボタンと、トリガー
            addPart(.generateBox(width: 0.3, height: 0.07, depth: 0.1, cornerRadius: 0.03), to: root, color: dark, at: SIMD3(0.27 * sign, 0.035, 0.2))
            addPart(.generateBox(width: 0.22, height: 0.11, depth: 0.1, cornerRadius: 0.04), to: root, color: dark, at: SIMD3(0.27 * sign, -0.075, 0.2))
        }
        // 表の面：スティック 2 本、十字のボタン、丸いボタン 4 つ
        for position in [SIMD3<Float>(0.26, 0.13, 0.06), SIMD3<Float>(-0.12, 0.13, -0.09)] {
            addPart(.generateCylinder(height: 0.08, radius: 0.075), to: root, color: dark, at: position)
        }
        addPart(.generateBox(width: 0.17, height: 0.03, depth: 0.055, cornerRadius: 0.01), to: root, color: dark, at: SIMD3(0.1, 0.105, -0.09))
        addPart(.generateBox(width: 0.055, height: 0.03, depth: 0.17, cornerRadius: 0.01), to: root, color: dark, at: SIMD3(0.1, 0.105, -0.09))
        for (dx, dz) in [(Float(0.065), Float(0)), (-0.065, 0), (0, 0.065), (0, -0.065)] {
            addPart(.generateCylinder(height: 0.03, radius: 0.036), to: root, color: accent, at: SIMD3(-0.27 + dx, 0.105, 0.06 + dz))
        }
        // 奥の縁のまんなかの、色の帯。正面から見える
        addPart(.generateBox(width: 0.2, height: 0.05, depth: 0.03, cornerRadius: 0.012), to: root, color: accent, at: SIMD3(0, 0.02, 0.215))
        return root
    }

    /// 小道具を置く。prop が無ければ、小道具を隠す
    private func place(_ prop: AvatarPropPose?) {
        for (activity, root) in props { root.isEnabled = activity == prop?.activity }
        guard let prop, prop.activity != .standard else { return }
        // 両肩のまんなかと、上半身の傾き。小道具は、上半身といっしょに動かす（手から離れないように）
        guard let left = rest[.leftUpperArm], let right = rest[.rightUpperArm] else {
            props[prop.activity]?.isEnabled = false
            return
        }
        let center = (left.entity.position(relativeTo: nil) + right.entity.position(relativeTo: nil)) / 2
        let base = rest[.leftShoulder] ?? left
        let lean = (base.entity.parent?.orientation(relativeTo: nil)).map { simd_normalize($0 * base.parent.inverse) } ?? simd_quatf(angle: 0, axis: up)
        let p = prop.position
        let position = center + lean.act(side * p.x + up * p.y + front * p.z)
        let orientation = lean * simd_quatf(simd_float3x3(columns: (side, up, front))) * prop.rotation
        let values = [position.x, position.y, position.z, orientation.vector.x, orientation.vector.y, orientation.vector.z, orientation.vector.w, prop.scale]
        guard values.allSatisfy(\.isFinite), prop.scale > 0, simd_length(orientation.vector) > 0.5 else {
            props[prop.activity]?.isEnabled = false
            return
        }
        let root: Entity
        if let made = props[prop.activity] {
            root = made
        } else {
            root = prop.activity == .keyboard ? makeKeyboard() : makeController()
            props[prop.activity] = root
            renderer.entities.append(root)
        }
        root.isEnabled = true
        root.position = position
        root.orientation = simd_normalize(orientation)
        root.scale = SIMD3(repeating: prop.scale)
    }

    private func pose(_ request: AvatarModelRequest) {
        let t = request.time
        func wave(_ period: Double, _ phase: Double = 0) -> Float { Float(sin(t * 2 * .pi / period + phase)) }
        func pitch(_ angle: Float) -> simd_quatf { simd_quatf(angle: angle, axis: side) }
        func yaw(_ angle: Float) -> simd_quatf { simd_quatf(angle: angle, axis: up) }
        func roll(_ angle: Float) -> simd_quatf { simd_quatf(angle: angle, axis: front) }
        func unit(_ value: Double) -> Float { Float(min(max(value, 0), 1)) }

        // 動きの大きさ
        let headMotion = Float(request.motion)
        let m = headMotion
        let talk = unit(request.talk)
        let hop = unit(request.hop)
        let speech = unit(request.mouth)

        // 声と言葉の調子
        let cue = request.cue
        let mood = cue.mood
        let joy = unit(mood.joy), anger = unit(mood.anger), sorrow = unit(mood.sorrow), surprise = unit(mood.surprise)
        let question = unit(mood.question)
        let emphasis = unit(cue.emphasis)
        let intonation = Float(min(max(cue.intonation, -1), 1)) * talk
        // 元気さで、身ぶりを大きく・小さくする
        let energy = 1 + 0.5 * Float(mood.energy)

        // カメラ映像から読み取った姿勢。映っている所だけ使い、映っていない所は自動の動きにする
        let body = request.mode == .camera ? request.body : nil
        // 動きの大きさが既定（60%）のとき、映像の動きをそのまま写す
        let follow = min(0.4 + headMotion, 1.4)
        let seenHead = (body?.head ?? 0) * min(follow, 1)
        let seenTorso = (body?.torso ?? 0) * min(follow, 1)
        func mix(_ a: Float, _ b: Float, _ w: Float) -> Float { a + (b - a) * w }

        // 体：足首を軸に、ゆっくり左右にゆれる（話しているあいだは、少し速いゆれが加わる）。
        // 上半身は逆へ少し戻して、頭が大きく振れないようにする。呼吸で胸がわずかに動く
        let breath = wave(3.4)
        let shift = wave(5.9, 0.7)
        var lean = m * (0.045 * shift + 0.03 * talk * energy * wave(1.3))
        var spineRoll = 0.012 * m * wave(5.3, 1) - lean * 0.5
        // 気分：怒りと悲しみで前かがみ、驚きでのけぞる。強く言った所で、上半身が小さく前へ出る
        var spinePitch = m * (0.05 * anger + 0.06 * sorrow - 0.05 * surprise - 0.02 * intonation + 0.025 * emphasis)
        var hipsYaw = 0.02 * m * wave(7.1)
        var sideways: Float = 0
        if let body, seenTorso > 0 {
            // 映像の人の動き：肩の傾きと、左右への動き
            lean = mix(lean, 0, seenTorso)
            spineRoll = mix(spineRoll, body.lean * follow, seenTorso)
            spinePitch = mix(spinePitch, 0, seenTorso)
            hipsYaw = mix(hipsYaw, 0, seenTorso)
            sideways = shoulderWidth * 0.5 * body.shiftX * follow * seenTorso
        }
        turn(.hips, by: yaw(hipsYaw))
        turn(.spine, by: roll(spineRoll) * pitch(spinePitch * 0.6))
        turn(.chest, by: pitch(-0.012 * m * breath + spinePitch * 0.4))
        turn(.upperChest, by: pitch(-0.008 * m * breath))

        // 頭：ゆっくり見回し、話し始めにうなずき、声に合わせて小さく動く。
        // 強く言った所でうなずき、声が高くなるとあごが上がる。問いかけで首をかしげ、悲しみでうつむく
        let h = headMotion
        var headYaw = 0.05 * h * (wave(6.3) + 0.5 * wave(2.9, 2)) / 1.5
        var headPitch = 0.025 * h * wave(4.7, 0.5) + 0.07 * h * hop + 0.018 * h * speech * wave(0.37)
            + h * (0.1 * emphasis - 0.06 * intonation + 0.12 * sorrow + 0.04 * anger - 0.06 * surprise)
        var headRoll = 0.025 * h * wave(8.3, 4) + 0.03 * h * talk * wave(2.6, 1)
            + h * (0.2 * question + 0.05 * joy * wave(1.1))
        if let body, seenHead > 0 {
            headYaw = mix(headYaw, body.headYaw * follow, seenHead)
            headPitch = mix(headPitch, body.headPitch * follow, seenHead)
            headRoll = mix(headRoll, body.headRoll * follow, seenHead)
        }
        turn(.neck, by: yaw(headYaw * 0.4) * pitch(headPitch * 0.4) * roll(headRoll * 0.4))
        turn(.head, by: yaw(headYaw * 0.6) * pitch(headPitch * 0.6) * roll(headRoll * 0.6))

        // 腕：下ろして、ひじを少し曲げる。話しているあいだは、左右の手をかわるがわる前へ上げる。
        // 強く言った所で、手を振り出す（左右かわるがわる。とくに強い所と、喜んでいるときは両手）。
        // 話し始めには、両手が小さく跳ねる
        let arms: [(upper: HumanoidBone, lower: HumanoidBone, hand: HumanoidBone, period: Double, phase: Double, turn: Int)] = [
            (.leftUpperArm, .leftLowerArm, .leftHand, 2.3, 0, 0),
            (.rightUpperArm, .rightLowerArm, .rightHand, 3.1, 1.9, 1),
        ]
        let both = max(min((emphasis - 0.75) * 4, 1), 0, joy)
        for arm in arms {
            let active: Float = cue.beat % 2 == arm.turn ? 1 : both
            let stroke = m * emphasis * active * (1 + 0.3 * anger)
            let gesture = m * talk * (0.5 + 0.5 * wave(arm.period, arm.phase)) * energy * (1 - 0.4 * sorrow)
            let jump = m * hop
            let lift = min(0.85 * gesture * (1 + 0.3 * intonation) + 0.55 * stroke + 0.3 * jump + 0.25 * m * joy * talk
                + 0.3 * m * surprise + 0.05 * m * speech * wave(0.41, arm.phase), 1.35)
            var upperTurn = simd_quatf(angle: 0, axis: up)
            if let axis = armAxis[arm.upper] {
                let down = simd_quatf(angle: armAngle[arm.upper] ?? 0, axis: axis)
                // 呼吸でわずかに開く。跳ねるときと驚いたときは、わきを開く
                let open = simd_quatf(angle: -(0.02 * m * breath + 0.03 * gesture + 0.14 * jump + 0.3 * m * surprise), axis: axis)
                // 前後にゆっくりゆれる。手を上げるときは、腕ごと前へ出して、体の前へ寄せる
                let swing = pitch(-(0.03 * m * wave(4.1, arm.phase) + 0.38 * lift))
                let inward = yaw(-(armSide[arm.upper] ?? 1) * 0.38 * max(gesture, stroke) * (1 - surprise))
                upperTurn = inward * swing * open * down
            }
            var lowerTurn = simd_quatf(angle: 0, axis: up)
            var wrist = simd_quatf(angle: 0, axis: up)
            if let axis = elbowAxis[arm.lower] {
                lowerTurn = simd_quatf(angle: 0.22 + 1.3 * lift, axis: axis)
                // 手首を小さく振る
                wrist = simd_quatf(angle: 0.3 * gesture * wave(0.83, arm.phase), axis: axis)
            }
            // 映像に腕が映っていたら、その向きに合わせる
            if let body, let from = armDirection[arm.upper] {
                let seen = (armSide[arm.upper] ?? 1) > 0 ? body.screenRight : body.screenLeft
                let weight = seen.weight * min(follow, 1)
                if weight > 0.001 {
                    func world(_ v: SIMD3<Float>) -> SIMD3<Float> { simd_normalize(side * v.x + up * v.y + front * v.z) }
                    let idle = upperTurn
                    upperTurn = simd_slerp(idle, simd_quatf(from: from, to: world(seen.upper)), weight)
                    var lowerWorld = upperTurn * lowerTurn
                    if let lowerFrom = armDirection[arm.lower] {
                        lowerWorld = simd_slerp(lowerWorld, simd_quatf(from: lowerFrom, to: world(seen.lower)), seen.lowerWeight * min(follow, 1))
                    }
                    lowerTurn = upperTurn.inverse * lowerWorld
                    wrist = simd_slerp(wrist, simd_quatf(angle: 0, axis: up), weight)
                }
            }
            turn(arm.upper, by: upperTurn)
            turn(arm.lower, by: lowerTurn)
            turn(arm.hand, by: wrist)
        }

        // 足：体重の乗っていないほうのひざを軽く曲げる。話しているあいだは、ひざで小さく弾む（喜んでいると大きく）。
        // 曲げたぶんだけ腰を下げて、足が床から浮かないようにする。話し始めには、つま先立ちで小さく跳ねる
        let bounce = (0.11 * m * talk * (0.5 + 0.5 * wave(0.62)) * energy + 0.07 * m * joy * (0.5 + 0.5 * wave(0.5))
            + 0.05 * m * emphasis) * (1 - seenTorso)
        var drop: Float?
        let legs: [(upper: HumanoidBone, lower: HumanoidBone, foot: HumanoidBone, free: Float)] = [
            (.leftUpperLeg, .leftLowerLeg, .leftFoot, max(shift, 0)),
            (.rightUpperLeg, .rightLowerLeg, .rightFoot, max(-shift, 0)),
        ]
        var length: Float = 0
        for leg in legs {
            let bend = bounce + 0.2 * m * leg.free * leg.free * (1 - seenTorso)
            turn(leg.upper, by: pitch(-bend) * roll(lean))
            turn(leg.lower, by: pitch(2 * bend))
            // 足の裏は、床に付けたままにする。浮いたほうは、つま先を少し下げる
            turn(leg.foot, by: roll(-lean) * pitch(-bend + 0.45 * m * hop + 0.5 * bend * leg.free))
            let reach = (legLength[leg.upper] ?? 0) + (legLength[leg.lower] ?? 0)
            length = max(length, reach)
            let lowered = reach * (1 - cos(bend) * cos(lean))
            drop = min(drop ?? lowered, lowered)
        }
        if let hipsRest, let rest = rest[.hips] {
            let jump = (top - lowerEdge(request.zoom)) * 0.035 * m * hop
            // 足を傾けたぶん、腰を横へ動かす（足の位置は変えない）
            let offset = up * (jump - (drop ?? 0)) - side * (length * sin(lean)) + side * sideways
            rest.entity.position = hipsRest + rest.parent.inverse.act(offset)
        }
        // 体のアニメーション（話しているあいだの身ぶり）を重ねる
        apply(request.mode == .auto ? request.gesture : nil)
        // 手もとの動き（キーボード・ゲームコントローラー）は、どの動かし方でも、その上に重ねる
        apply(hands: request.hands)
        place(request.hands?.prop)
        entity.invalidateSkinPose()

        // 顔：カメラ映像から動かすときは、映っている人の口・目・表情を写す。顔が映っていないあいだは、声と言葉から
        let seenFace = body?.face ?? 0
        let mouthOpen = mix(speech, body?.mouth ?? 0, seenFace)
        let faceJoy = mix(joy, body?.smile ?? 0, seenFace)
        let faceAnger = anger * (1 - seenFace)
        let faceSorrow = sorrow * (1 - seenFace)
        let faceSurprise = mix(max(surprise, 0.5 * emphasis * max(intonation, 0)), max(((body?.brow ?? 0) - 0.4) / 0.6, 0) * 0.8, seenFace)
        let closedEyes = max(Float(min(max(request.blink, 0), 1)), (body?.eyes ?? 0) * seenFace)

        // 口：声の大きさ（または映像の口の開き）で開く。開き方に少し変化を付ける（「あ」と「お」を混ぜる）
        let open = CGFloat(mouthOpen)
        let vary = 0.5 + 0.5 * sin(t * 9.1)
        var weights: [ExpressionKey: CGFloat] = [:]
        for preset in [ExpressionPreset.aa, .ih, .ou, .ee, .oh, .blink, .happy, .angry, .sad, .surprised] where expressions.contains(.preset(preset)) {
            weights[.preset(preset)] = 0
        }
        if expressions.contains(.preset(.oh)), expressions.contains(.preset(.aa)) {
            weights[.preset(.aa)] = open * (0.6 + 0.4 * vary)
            weights[.preset(.oh)] = open * 0.4 * (1 - vary)
        } else if expressions.contains(.preset(.aa)) {
            weights[.preset(.aa)] = open
        }
        // 表情：言葉から読み取った気分。口を大きく開けているあいだは、少し弱める（口の形がくずれないように）。
        // いちばん強い気分を主に出す（表情どうしを重ねると、顔がくずれるモデルがある）
        let calm = 1 - 0.3 * mouthOpen
        let strongest = max(faceJoy, faceAnger, faceSorrow, faceSurprise)
        func face(_ preset: ExpressionPreset, _ value: Float) {
            guard expressions.contains(.preset(preset)), strongest > 0 else { return }
            let share = value >= strongest ? 1 : value / strongest * 0.4
            weights[.preset(preset)] = CGFloat(min(value * 0.8 * share * calm, 1))
        }
        face(.happy, faceJoy)
        face(.angry, faceAnger)
        face(.sad, faceSorrow)
        face(.surprised, faceSurprise)
        if expressions.contains(.preset(.blink)) {
            // 笑った目は、もう細くなっている。まばたきを重ねすぎない
            weights[.preset(.blink)] = CGFloat(closedEyes * (1 - 0.7 * faceJoy))
        }
        if !weights.isEmpty { entity.setExpressions(weights) }
    }

    /// 髪や服のゆれを進める。続きの時刻なら、そのぶんだけ進める。飛んだら、静かな状態からやり直す
    private func simulate(to time: Double) {
        let step = lastTime.map { time - $0 }
        lastTime = time
        if let step, step >= 0, step <= 0.25 {
            entity.update(deltaTime: step)
        } else {
            entity.resetSpringBones()
            entity.update(deltaTime: 0)
        }
    }

    // MARK: 描画

    /// 映す範囲の下の端（世界での高さ）
    private func lowerEdge(_ zoom: Double) -> Float { geometry.lowerEdge(zoom) }

    /// spread は、表示範囲の高さを 1 とした、描く絵の高さ。カメラの位置は変えずに、映す角度だけ広げる
    private func frame(_ request: AvatarModelRequest, spread: Float) {
        let half = Self.fieldOfView / 2 * .pi / 180
        camera.camera.fieldOfViewInDegrees = 2 * atan(tan(half) * max(spread, 1)) * 180 / .pi
        let bottom = lowerEdge(request.zoom)
        let upper = geometry.upperEdge(request.zoom)
        let visible = upper - bottom
        let distance = visible / 2 / tan(Self.fieldOfView / 2 * .pi / 180)
        let look = SIMD3<Float>(centerX, (upper + bottom) / 2, 0)
        // モデルの向きは、カメラをモデルのまわりで動かして付ける（モデルの側の座標は変えない）。
        // モデルが画面の右を向くのは、カメラがモデルの左手側へ回るのと同じ
        let yaw = Float(min(max(request.yaw, -.pi), .pi))
        let pitch = Float(min(max(request.pitch, -AvatarSettings.pitchLimit), AvatarSettings.pitchLimit))
        let around = simd_quatf(angle: -yaw, axis: up).act(front)
        let direction = simd_normalize(around * cos(pitch) + up * sin(pitch))
        camera.look(at: look, from: look + direction * distance, relativeTo: nil)
    }

    private func texture(width: Int, height: Int) -> (any MTLTexture)? {
        if let target, target.width == width, target.height == height { return target }
        // RealityKit は、描いた値をそのまま書き込む。sRGB の形式にして、書き込むときに変換させる
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        target = device.makeTexture(descriptor: descriptor)
        return target
    }

    /// ライトの明るさを変える。光とまわりの明るさを、同じ割合で変える
    private func setLight(_ value: Double) {
        let level = Float(min(max(value.isFinite ? value : 1, AvatarSettings.lightRange.lowerBound), AvatarSettings.lightRange.upperBound))
        guard level != lightLevel else { return }
        lightLevel = level
        entity.setMToonLighting(direction: toLight, color: SIMD3(repeating: level), ambient: SIMD3(repeating: Self.ambient * level))
        light.components.set(DirectionalLightComponent(color: .white, intensity: Self.lightIntensity * level))
        for item in propParts { item.part.model?.materials = [propMaterial(item.color)] }
    }

    private func draw(_ request: AvatarModelRequest, completion: @escaping @Sendable (CIImage?) -> Void) throws {
        // 余白は上にだけ欲しいが、カメラは上下に同じだけ広げて描く（見え方を変えないため）。下の余白は、あとで捨てる
        let side = max(request.side, 0)
        let extra = max(request.top, 0)
        guard request.width > 0, request.height > 0, side <= 8192, extra <= 8192,
              request.width + side * 2 <= 8192, request.height + extra * 2 <= 8192,
              let texture = texture(width: request.width + side * 2, height: request.height + extra * 2)
        else {
            completion(nil)
            return
        }
        frame(request, spread: Float(request.height + extra * 2) / Float(request.height))
        setLight(request.light)
        pose(request)
        simulate(to: request.time)
        entity.waitForMToonParameterWrites()

        let device = device
        let commands = commands
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        try renderer.updateAndRender(deltaTime: 0, cameraOutput: output, onComplete: { _ in
            Self.read(texture, dropping: extra, device: device, commands: commands, completion: completion)
        })
    }

    /// 描いた絵を、GPU からメモリへ写して渡す。描く先は次のフレームで使い回すので、写しを作る。
    /// dropping は、下の端から捨てる行の数
    private nonisolated static func read(_ texture: any MTLTexture, dropping: Int, device: any MTLDevice, commands: any MTLCommandQueue, completion: @escaping @Sendable (CIImage?) -> Void) {
        let width = texture.width
        let height = max(texture.height - dropping, 1)
        let bytesPerRow = width * 4
        let length = bytesPerRow * height
        guard let buffer = device.makeBuffer(length: length, options: .storageModeShared),
              let command = commands.makeCommandBuffer(),
              let blit = command.makeBlitCommandEncoder()
        else {
            completion(nil)
            return
        }
        blit.copy(
            from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: length
        )
        blit.endEncoding()
        command.addCompletedHandler { finished in
            guard finished.error == nil, let space = CGColorSpace(name: CGColorSpace.sRGB) else {
                completion(nil)
                return
            }
            // アルファは掛け済みで入っている
            let data = Data(bytes: buffer.contents(), count: length)
            completion(CIImage(bitmapData: data, bytesPerRow: bytesPerRow, size: CGSize(width: width, height: height), format: .RGBA8, colorSpace: space))
        }
        command.commit()
    }
}
