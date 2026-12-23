//
//  AnisetteData.swift
//  XKit
//
//  Created by Kabir Oberai on 19/11/19.
//  Copyright © 2019 Kabir Oberai. All rights reserved.
//

import Foundation

public struct AnisetteData {

    private static let clientTimeFormat = Date.ISO8601FormatStyle(
        dateSeparator: .dash,
        dateTimeSeparator: .standard,
        timeSeparator: .colon,
        timeZoneSeparator: .omitted,
        includingFractionalSeconds: false,
        timeZone: .gmt
    )

    /// `X-Apple-I-Locale`
    static let iLocaleKey = "X-Apple-I-Locale"
    /// `X-Apple-Locale`
    static let localeKey = "X-Apple-Locale"
    public let locale: Locale = .current

    /// `X-Apple-I-TimeZone`
    static let timeZoneKey = "X-Apple-I-TimeZone"
    public let timeZone: TimeZone = .current

    /// `X-Apple-I-Client-Time`
    static let clientTimeKey = "X-Apple-I-Client-Time"
    public let clientTime: Date

    /// `X-Apple-I-MD-RINFO`
    static let routingInfoKey = "X-Apple-I-MD-RINFO"
    public let routingInfo: UInt64

    /// `X-Apple-I-MD-M`
    static let machineIDKey = "X-Apple-I-MD-M"
    public let machineID: String

    /// `X-Apple-I-MD-LU`
    static let localUserIDKey = "X-Apple-I-MD-LU"
    public let localUserID: String

    /// `X-Apple-I-MD`
    static let oneTimePasswordKey = "X-Apple-I-MD"
    public let oneTimePassword: String

    public var deviceInfo: DeviceInfo

    public var dictionary: [String: String] {
        [
            Self.localeKey: Self.localeIdentifier(for: locale),
            Self.timeZoneKey: timeZone.abbreviation() ?? "UTC",
            Self.clientTimeKey: clientTime.formatted(Self.clientTimeFormat),
            Self.routingInfoKey: "\(routingInfo)",
            Self.machineIDKey: machineID,
            Self.localUserIDKey: localUserID,
            Self.oneTimePasswordKey: oneTimePassword,
        ]
        .merging(deviceInfo.dictionary) { _, b in b }
    }

    /// GSA doesn't like "en_US@rg=...", which iPhones have when their region isn't their
    /// language's; it has to be just "en_US".
    static func localeIdentifier(for locale: Locale) -> String {
        guard let language = locale.language.languageCode?.identifier,
              let region = locale.region?.identifier
        else { return "en_US" }
        return "\(language)_\(region)"
    }

    /// The same anisette for requests to Xcode's services: see ``DeviceInfo/forXcode``.
    public var forXcode: AnisetteData {
        var copy = self
        copy.deviceInfo = deviceInfo.forXcode
        return copy
    }

}
