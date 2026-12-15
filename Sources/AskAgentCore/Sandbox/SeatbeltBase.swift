internal import AemiLisp
internal import AemiSeatbelt

/// The deny-default base a restricted-read profile starts from (roadmap 0042): what any process needs to start, find
/// its user, log, trust a certificate, use a terminal and read the system. Everything else is denied, then the
/// policy's own allowances and protections follow.
///
/// Authored declaratively via `AemiSeatbelt` (`SBStatement` / `SBFilter`) with zero string concatenation.
enum SeatbeltBase {
    private static let zeroSpan = LispByteSpan(start: 0, end: 0)

    static var statements: [SBStatement] {
        let sysctlFilters = sysctls.map { item -> SBFilter in
            item.prefix ? .sysctlNamePrefix(.literal(item.name)) : .sysctlName(.literal(item.name))
        }
        return [
            .allow(.processExec, .processFork),
            .allow(.signal) { .targetSameSandbox },
            .allow(.processInfoAll) { .targetSameSandbox },
            .allow([.sysctlRead], filters: sysctlFilters),
            .allow(.machLookup) {
                .globalName(machServices.map(SBStringExpr.literal))
            },
            .allow(.ipcPosixShmReadAll) {
                SBFilter.ipcPosixNamePrefix("apple.cfprefs.")
                SBFilter.ipcPosixName("apple.shm.notification_center")
            },
            .allow(.ipcPosixSem),
            .allow(.userPreferenceRead),
            .allow(.systemMacSyscall) {
                .predicate(name: "mac-policy-name", arguments: [.string("vnguard")], span: zeroSpan)
            },
            .allow(.systemMacSyscall) {
                .requireAll {
                    SBFilter.predicate(name: "mac-policy-name", arguments: [.string("Sandbox")], span: zeroSpan)
                    SBFilter.predicate(name: "mac-syscall-number", arguments: [.integer(67)], span: zeroSpan)
                }
            },
            .allow(.networkOutbound) {
                .literal("/private/var/run/syslog")
            },
            .allow(.pseudoTty),
            .allow(.fileReadAll, .fileWriteAll, .fileIoctl) {
                SBFilter.literal("/dev/null")
                SBFilter.literal("/dev/zero")
                SBFilter.literal("/dev/tty")
                SBFilter.literal("/dev/ptmx")
                SBFilter.literal("/dev/dtracehelper")
                SBFilter.regex(#"^/dev/ttys[0-9]+$"#)
                SBFilter.subpath("/dev/fd")
            },
            .allow(.fileReadMetadata),
            .allow(.fileReadAll) { .literal("/") },
            .allow([.fileReadAll], filters: SandboxPolicy.systemReadRoots.map { .subpath(.literal($0)) })
        ]
    }

    /// Mach services a process needs to start, find its user, log, trust a certificate and read preferences.
    private static let machServices = names(
        """
        com.apple.system.opendirectoryd.libinfo com.apple.system.opendirectoryd.membership
        com.apple.system.DirectoryService.libinfo_v1 com.apple.bsd.dirhelper com.apple.logd com.apple.logd.events
        com.apple.system.logger com.apple.diagnosticd com.apple.system.notification_center com.apple.trustd
        com.apple.trustd.agent com.apple.secinitd com.apple.cfprefsd.daemon com.apple.cfprefsd.agent
        com.apple.analyticsd com.apple.espd
        """
    )

    /// The sysctls runtimes read, by exact name, then by prefix.
    private static let sysctls: [(name: String, prefix: Bool)] =
        names(
            """
            hw.activecpu hw.busfrequency_compat hw.byteorder hw.cacheconfig hw.cachelinesize_compat hw.cpufamily
            hw.cpufrequency hw.cpufrequency_compat hw.cputype hw.l1dcachesize_compat hw.l1icachesize_compat
            hw.l2cachesize_compat hw.l3cachesize_compat hw.logicalcpu hw.logicalcpu_max hw.machine hw.memsize hw.model
            hw.ncpu hw.nperflevels hw.packages hw.pagesize hw.pagesize_compat hw.physicalcpu hw.physicalcpu_max
            hw.tbfrequency_compat hw.vectorunit kern.argmax kern.hostname kern.maxfilesperproc kern.maxproc
            kern.osproductversion kern.osrelease kern.ostype kern.osvariant_status kern.osversion kern.secure_kernel
            kern.sysv.semmns kern.usrstack64 kern.version machdep.cpu.brand_string sysctl.proc_cputype vm.loadavg
            """
        )
        .map { ($0, false) }
        + names("hw.optional.arm. hw.optional.armv8_ hw.perflevel kern.proc.pgrp. kern.proc.pid. net.routetable.")
        .map { ($0, true) }

    /// Whitespace-separated names, as a list.
    private static func names(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}
