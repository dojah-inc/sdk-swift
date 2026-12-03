//
//  LivenessWidgetResult.swift
//

import Foundation

/// Result posted by the hosted liveness page. The biometric frame is kept for the
/// existing image check and is not included in logs.
struct LivenessWidgetResult: Equatable {
    let sessionId: String?
    let verdict: String?
    let baseFrame: String?
    let code: String?

    static func parse(_ payload: String) -> LivenessWidgetResult? {
        guard
            let data = payload.data(using: .utf8),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        let nested = root["result"] as? [String: Any]
        let source = nested ?? root
        let details = source["details"] as? [String: Any]
        return LivenessWidgetResult(
            sessionId: string(source["session_id"]) ?? string(root["session_id"]),
            verdict: string(source["result"]) ?? string(root["result"]),
            baseFrame: string(source["base_frame"]),
            code: string(details?["code"]) ?? string(root["code"])
        )
    }

    private static func string(_ value: Any?) -> String? {
        value as? String
    }
}
