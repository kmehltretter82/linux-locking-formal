/*
 * P3.7: P-states for QEMU's four CPUs, so that acpi-cpufreq loads in the
 * KVM guest and schedutil runs.  QEMU's DSDT names the CPUs \_SB.CPUS.C000
 * and on (hw/acpi/cpu.c).  The control and status registers are I/O ports
 * that no QEMU device decodes: writes go nowhere, which is all the driver
 * needs.  _PSD puts the four CPUs in one SW_ALL domain, so there is one
 * shared policy (sugov_update_shared() takes update_lock under the rq lock)
 * and no fast switching (the sugov kthread does the frequency change).
 * Compile: iasl cpufreq-ssdt.dsl; pass with -acpitable file=cpufreq-ssdt.aml
 */
DefinitionBlock ("", "SSDT", 2, "P37", "CPUFREQ", 0x00000001)
{
    External (\_SB.CPUS.C000, DeviceObj)
    External (\_SB.CPUS.C001, DeviceObj)
    External (\_SB.CPUS.C002, DeviceObj)
    External (\_SB.CPUS.C003, DeviceObj)

    Name (\P37C, Package (0x02) {
        ResourceTemplate () { Register (SystemIO, 0x10, 0x00, 0x0000000000000E90, ,) },
        ResourceTemplate () { Register (SystemIO, 0x10, 0x00, 0x0000000000000E92, ,) }
    })
    Name (\P37S, Package (0x03) {
        Package (0x06) { 2000, 10000, 10, 10, 0x00, 0x00 },
        Package (0x06) { 1500,  7000, 10, 10, 0x01, 0x01 },
        Package (0x06) { 1000,  4000, 10, 10, 0x02, 0x02 }
    })
    Name (\P37D, Package (0x01) {
        Package (0x05) { 0x05, 0x00, 0x00, 0xFC, 0x04 }
    })

    Scope (\_SB.CPUS.C000) {
        Method (_PCT, 0) { Return (\P37C) }
        Method (_PSS, 0) { Return (\P37S) }
        Method (_PSD, 0) { Return (\P37D) }
    }
    Scope (\_SB.CPUS.C001) {
        Method (_PCT, 0) { Return (\P37C) }
        Method (_PSS, 0) { Return (\P37S) }
        Method (_PSD, 0) { Return (\P37D) }
    }
    Scope (\_SB.CPUS.C002) {
        Method (_PCT, 0) { Return (\P37C) }
        Method (_PSS, 0) { Return (\P37S) }
        Method (_PSD, 0) { Return (\P37D) }
    }
    Scope (\_SB.CPUS.C003) {
        Method (_PCT, 0) { Return (\P37C) }
        Method (_PSS, 0) { Return (\P37S) }
        Method (_PSD, 0) { Return (\P37D) }
    }
}
