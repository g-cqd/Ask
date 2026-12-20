// The basalt settings, declared with their section (roadmap 0209).
extension SettingCatalog {
    static let basalt: [Setting] = BasaltSection.settings.all.map(\.row)
}
