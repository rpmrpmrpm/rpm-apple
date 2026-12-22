import RPMKit

/// The words for the account's rpm cloud storage, on the settings page and in the Add music sheet.
@MainActor enum CloudUsage {
    /// "12 GB of 100 GB used", "almost full" and "full" near the end, or what is used of unlimited
    /// storage.
    static func said(_ quota: CloudQuota) -> String {
        guard let full = full(quota) else {
            return Loc.get("Cloud_UsageUnlimited", DownloadsPage.size(quota.usedBytes))
        }
        let key = full > 0.95 ? "Cloud_UsageFull" : full > 0.8 ? "Cloud_UsageAlmostFull" : "Cloud_Usage"
        return Loc.get(key, DownloadsPage.size(quota.usedBytes), DownloadsPage.size(quota.quotaBytes))
    }

    /// How full the storage is, from 0 to 1. Nil for unlimited storage, which has no bar.
    static func full(_ quota: CloudQuota) -> Double? {
        guard !quota.unlimited, quota.quotaBytes > 0 else { return nil }
        return Double(quota.usedBytes) / Double(quota.quotaBytes)
    }
}
