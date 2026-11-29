import Foundation
import SwiftData

@Model
final class CheckInPhoto {
    var id: UUID = UUID()
    var date: Date = Date()
    @Attribute(.externalStorage) var imageData: Data = Data()
    init(date: Date = Date(), imageData: Data) {
        self.date = date
        self.imageData = imageData
    }
}

@Model
final class SurveyEntry {
    var id: UUID = UUID()
    var date: Date = Date()
    var skinFeel: Int = 3
    var sleepHours: Double = 7
    var sunExposure: String = "Low"
    var note: String = ""
    init(skinFeel: Int, sleepHours: Double, sunExposure: String, note: String) {
        self.skinFeel = skinFeel
        self.sleepHours = sleepHours
        self.sunExposure = sunExposure
        self.note = note
    }
}
