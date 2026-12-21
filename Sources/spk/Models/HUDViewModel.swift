import Foundation
import Combine

enum HUDState {
    case listening
    case processing
    case refining
    case success
    case error
    case confirmCancel
}

class HUDViewModel: ObservableObject {
    static let shared = HUDViewModel()
    
    @Published var text: String = ""
    @Published var levels: [Float] = Array(repeating: 0, count: AudioSpectrum.bandCount)
    @Published var state: HUDState = .listening
    @Published var isVisible: Bool = false
    
    func reset() {
        text = ""
        levels = Array(repeating: 0, count: AudioSpectrum.bandCount)
        state = .listening
    }
}
