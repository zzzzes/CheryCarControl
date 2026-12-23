import Foundation
import CheryVehicleSDK

/// 离线演示数据。全部为合成值，不联网、不登录、不代表任何真实车辆。
enum DemoData {
    static let cars: [Car] = [
        // 2024 款艾瑞泽 8 1.6T 智版：默认展示随包内置的真实 3D 车模（钻石银 + 黑色内饰）。
        Car(json: .object([
            "vin": .string("LSJDA2E31MB000004"),
            "vehicleName": .string("艾瑞泽 8 2024款 1.6T 智"),
            "plateNumber": .string("皖A00004"),
            "platform": .string("1"),
            "powerType": .string("1"),
            "sunroofType": .string("1"),
            "dkType": .string("0"),
        ])),
        Car(json: .object([
            "vin": .string("LSJDA2E31MB000001"),
            "vehicleName": .string("瑞虎 8 PLUS"),
            "plateNumber": .string("皖A00001"),
            "platform": .string("0"),
            "powerType": .string("2"),
            "sunroofType": .string("1"),
            "dkType": .string("0"),
        ])),
        Car(json: .object([
            "vin": .string("LSJDA2E31MB000002"),
            "vehicleName": .string("星途 瑶光 C-DM"),
            "plateNumber": .string("皖A00002"),
            "platform": .string("2"),
            "powerType": .string("2"),
            "sunroofType": .string("1"),
            "dkType": .string("0"),
        ])),
        Car(json: .object([
            "vin": .string("LSJDA2E31MB000003"),
            "vehicleName": .string("星途 凌云 400T"),
            "plateNumber": .string("皖A00003"),
            "platform": .string("1"),
            "powerType": .string("1"),
            "sunroofType": .string("0"),
            "dkType": .string("0"),
        ])),
    ].compactMap { $0 }

    static func initialState(for car: Car) -> [String: JSON] {
        let common: [String: JSON] = [
            "vin": .string(car.vin),
            "time": .string("2026-12-18 14:15:00"),
            "doorLock": .string("0"),
            "engineState": .string("0"),
            "odometer": .number(car.platform == "2" ? 8640 : 12345),
            "oilSurplus": .number(car.platform == "2" ? 54 : 68),
            "mileageSurplus": .number(car.platform == "2" ? 520 : 410),
            "electricitySurplus": .number(car.platform == "2" ? 82 : 76),
            "electricitymileage": .number(car.platform == "2" ? 135 : 92),
            "lat": .string(car.platform == "2" ? "31.334012" : "31.230416"),
            "lon": .string(car.platform == "2" ? "118.382741" : "121.473701"),
        ]
        // NTSP 车况：空调 0 开 / 1 关；胎压 bar，左后胎低压告警(2)演示告警态。
        let ntsp: [String: JSON] = [
            "airState": .string("1"),
            "tyreUnit": .string("bar"),
            "lFrontTyre": .string("2.4"), "rFrontTyre": .string("2.4"),
            "lRearTyre": .string("1.9"), "rRearTyre": .string("2.3"),
            "lFrontTyreTemp": .string("35"), "rFrontTyreTemp": .string("36"),
            "lRearTyreTemp": .string("39"), "rRearTyreTemp": .string("33"),
            "lFrontTyreCall": .string("0"), "rFrontTyreCall": .string("0"),
            "lRearTyreCall": .string("2"), "rRearTyreCall": .string("0"),
        ]
        // STSP 车况：胎压字段名带 Psi 但原值即 bar，无独立告警码（解析为未知）。
        let stsp: [String: JSON] = [
            "soc": .number(82),
            "electricEnduranceMileage": .number(135),
            "lfbfPsi": .string("2.6"), "rhbfPsi": .string("2.6"),
            "lfatPsi": .string("2.5"), "rhatPsi": .string("2.5"),
            "leftFrontTireTemperature": .string("31"),
            "rightFrontTireTemperature": .string("32"),
            "leftBackTireTemperature": .string("30"),
            "rightBackTireTemperature": .string("30"),
        ]
        return common.merging(car.platform == "2" ? stsp : ntsp) { _, new in new }
    }

    /// 合成权限清单，走 SDK 的真实解析器，保证三态语义一致。
    static func permissions(for car: Car) -> JSON {
        car.platform == "2"
            ? .object(["funs": .array([
                .object(["cmdCode": .string("00623")]),
                .object(["cmdCode": .string("00625")]),
                .object(["cmdCode": .string("00657")]),
                .object(["cmdCode": .string("00714")]),
                .object(["cmdCode": .string("00715")]),
                .object(["cmdCode": .string("00717")]),
                .object(["cmdCode": .string("00718")]),
                .object(["cmdCode": .string("00719")]),
                .object(["cmdCode": .string("00749")]),
                .object(["cmdCode": .string("00779")]),
                .object(["cmdCode": .string("00784")]),
                .object(["cmdCode": .string("1010")]),
              ])])
            : .array([
                .object(["id": .string("209")]),
                .object(["id": .string("207")]),
                .object(["id": .string("1130")]),
              ])
    }

    /// 合成的 DTSP 行程记录（字段按 SDK 文档已观察到的名字，不含真实轨迹）。
    static func tripRecord() -> TripRecordData {
        TripRecordData(
            settings: .object([
                "switchState": .number(1),
                "positionSwitchState": .number(1),
            ]),
            summary: .object([
                "consumeTime": .number(42),
                "distance": .number(28.6),
                "consumeTimeSum": .number(1260),
                "distanceSum": .number(842.5),
            ]),
            detail: .object([
                "startTime": .string("2026-12-18 08:12:00"),
                "endTime": .string("2026-12-18 08:54:00"),
                "distance": .number(28.6),
                "mileage": .number(842.5),
                "points": .array([
                    .object(["lon": .number(121.473701), "lat": .number(31.230416)]),
                    .object(["lon": .number(121.483102), "lat": .number(31.236780)]),
                    .object(["lon": .number(121.492554), "lat": .number(31.241905)]),
                ]),
            ]),
            settingsError: nil, summaryError: nil, detailError: nil)
    }
}
