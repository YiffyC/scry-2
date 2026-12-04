//! Windows read-only backend: Toolhelp discovery, ReadProcessMemory, and
//! VirtualQueryEx regions annotated with loaded-module paths.

use std::collections::HashMap;
use std::mem::{size_of, zeroed};
use windows_sys::Win32::Foundation::{
    CloseHandle, GetLastError, ERROR_ACCESS_DENIED, ERROR_BAD_LENGTH, ERROR_INVALID_ADDRESS,
    ERROR_INVALID_HANDLE, ERROR_INVALID_PARAMETER, ERROR_NOACCESS, ERROR_NO_MORE_FILES,
    ERROR_PARTIAL_COPY, HANDLE, INVALID_HANDLE_VALUE,
};
use windows_sys::Win32::System::Diagnostics::Debug::ReadProcessMemory;
use windows_sys::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, Module32FirstW, Module32NextW, Process32FirstW, Process32NextW,
    MODULEENTRY32W, PROCESSENTRY32W, TH32CS_SNAPMODULE, TH32CS_SNAPMODULE32, TH32CS_SNAPPROCESS,
};
use windows_sys::Win32::System::Threading::{
    OpenProcess, QueryFullProcessImageNameW, PROCESS_QUERY_INFORMATION,
    PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_VM_READ,
};

use windows_sys::Win32::System::Memory::{
    VirtualQueryEx, MEMORY_BASIC_INFORMATION, MEM_COMMIT, PAGE_EXECUTE, PAGE_EXECUTE_READ,
    PAGE_EXECUTE_READWRITE, PAGE_EXECUTE_WRITECOPY, PAGE_GUARD, PAGE_READONLY, PAGE_READWRITE,
    PAGE_WRITECOPY,
};
use windows_sys::Win32::System::SystemInformation::{GetSystemInfo, SYSTEM_INFO};

use crate::{MapEntry, PlatformError};

/// Owns only a valid Win32 handle. Every early return closes it.
struct Handle(HANDLE);

impl Handle {
    fn new(raw: HANDLE) -> Result<Self, PlatformError> {
        if raw.is_null() || raw == INVALID_HANDLE_VALUE {
            // SAFETY: GetLastError takes no arguments; called immediately
            // after the failing API, before any other Win32 call.
            Err(platform_error(unsafe { GetLastError() }))
        } else {
            Ok(Self(raw))
        }
    }
}

impl Drop for Handle {
    fn drop(&mut self) {
        // SAFETY: construction rejects invalid handles, and this owner is
        // neither cloned nor copied. No caller closes the borrowed handle.
        unsafe { CloseHandle(self.0) };
    }
}

fn platform_error(code: u32) -> PlatformError {
    match code {
        ERROR_ACCESS_DENIED => PlatformError::PermissionDenied,
        ERROR_INVALID_PARAMETER | ERROR_INVALID_HANDLE => PlatformError::NoProcess,
        _ => PlatformError::IoError,
    }
}

fn wide_string(units: &[u16]) -> String {
    let end = units
        .iter()
        .position(|&unit| unit == 0)
        .unwrap_or(units.len());
    String::from_utf16_lossy(&units[..end])
}

/// Best-effort executable path, not command-line arguments. A protected or
/// disappearing process still remains discoverable by its snapshot name.
fn executable_path(pid: u32) -> Option<String> {
    // SAFETY: only limited query rights are requested; no inherited handle.
    let handle =
        Handle::new(unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) }).ok()?;
    let mut buffer = vec![0u16; 32_768];
    let mut length = buffer.len() as u32;
    // SAFETY: buffer owns `length` writable UTF-16 units and handle is live.
    let ok = unsafe { QueryFullProcessImageNameW(handle.0, 0, buffer.as_mut_ptr(), &mut length) };
    if ok == 0 {
        None
    } else {
        Some(String::from_utf16_lossy(&buffer[..length as usize]))
    }
}

/// A read handle owned by one walker invocation, never cached across calls
/// or process ids. Holding it avoids repeating OpenProcess for every pointer.
pub struct ProcessReader {
    handle: Handle,
}

impl ProcessReader {
    pub fn open(pid: i32) -> Result<Self, PlatformError> {
        if pid <= 0 {
            return Err(PlatformError::NoProcess);
        }
        // SAFETY: request read-only process access, without inheriting the handle.
        let handle = Handle::new(unsafe { OpenProcess(PROCESS_VM_READ, 0, pid as u32) })?;
        Ok(Self { handle })
    }

    pub fn read_bytes(&self, addr: u64, size: usize) -> Result<Vec<u8>, PlatformError> {
        if size == 0 {
            return Ok(Vec::new());
        }
        let address = usize::try_from(addr).map_err(|_| PlatformError::Unmapped)?;
        address.checked_add(size).ok_or(PlatformError::Unmapped)?;
        let mut buffer = Vec::new();
        buffer
            .try_reserve_exact(size)
            .map_err(|_| PlatformError::IoError)?;
        buffer.resize(size, 0u8);
        let mut bytes_read = 0usize;
        // SAFETY: the destination owns `size` writable bytes. The source is never
        // dereferenced by Rust; Windows validates it in the target process.
        let ok = unsafe {
            ReadProcessMemory(
                self.handle.0,
                address as *const _,
                buffer.as_mut_ptr().cast(),
                size,
                &mut bytes_read,
            )
        };
        if ok == 0 {
            // SAFETY: preserve the error immediately after ReadProcessMemory.
            let code = unsafe { GetLastError() };
            return Err(match code {
                ERROR_PARTIAL_COPY
                | ERROR_NOACCESS
                | ERROR_INVALID_ADDRESS
                | ERROR_INVALID_PARAMETER => PlatformError::Unmapped,
                other => platform_error(other),
            });
        }
        if bytes_read != size {
            return Err(PlatformError::Unmapped);
        }
        Ok(buffer)
    }
}

pub fn read_bytes(pid: i32, addr: u64, size: usize) -> Result<Vec<u8>, PlatformError> {
    if size == 0 {
        return Ok(Vec::new());
    }
    ProcessReader::open(pid)?.read_bytes(addr, size)
}

/// Normalize Win32 access capabilities into the existing map-entry contract.
/// Guard pages must never be treated as readable, even when their base
/// protection is PAGE_READWRITE: reading one changes the target's state.
fn permissions(protection: u32) -> &'static str {
    if protection & PAGE_GUARD != 0 {
        return "---p";
    }
    match protection & 0xff {
        PAGE_READONLY => "r--p",
        PAGE_READWRITE | PAGE_WRITECOPY => "rw-p",
        PAGE_EXECUTE => "--xp",
        PAGE_EXECUTE_READ => "r-xp",
        PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY => "rwxp",
        _ => "---p",
    }
}

fn module_paths(pid: u32) -> Result<HashMap<usize, String>, PlatformError> {
    // The loader may mutate its module list during a snapshot. Windows
    // documents ERROR_BAD_LENGTH as retryable; bound retries to three.
    let mut snapshot = None;
    for _ in 0..3 {
        // SAFETY: module snapshots take a process id, not a borrowed pointer.
        let raw = unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32, pid) };
        if raw != INVALID_HANDLE_VALUE && !raw.is_null() {
            snapshot = Some(Handle(raw));
            break;
        }
        // SAFETY: capture the error immediately after the failed snapshot.
        let code = unsafe { GetLastError() };
        if code != ERROR_BAD_LENGTH {
            return Err(platform_error(code));
        }
    }
    let snapshot = snapshot.ok_or(PlatformError::IoError)?;
    // SAFETY: this is a plain Win32 output structure; dwSize is initialized below.
    let mut entry: MODULEENTRY32W = unsafe { zeroed() };
    entry.dwSize = size_of::<MODULEENTRY32W>() as u32;
    // SAFETY: the snapshot is live and entry points to writable storage.
    let mut available = unsafe { Module32FirstW(snapshot.0, &mut entry) };
    let mut paths = HashMap::new();
    loop {
        if available == 0 {
            // SAFETY: capture the enumeration result before another API call.
            let code = unsafe { GetLastError() };
            return if code == ERROR_NO_MORE_FILES {
                Ok(paths)
            } else {
                Err(platform_error(code))
            };
        }
        paths.insert(entry.modBaseAddr as usize, wide_string(&entry.szExePath));
        // SAFETY: same live snapshot and initialized output storage.
        available = unsafe { Module32NextW(snapshot.0, &mut entry) };
    }
}

pub fn list_maps(pid: i32) -> Result<Vec<MapEntry>, PlatformError> {
    if pid <= 0 {
        return Err(PlatformError::NoProcess);
    }
    // SAFETY: VirtualQueryEx requires QUERY_INFORMATION; no write, operation,
    // or debug privilege is requested. Module snapshots need read access.
    let handle = Handle::new(unsafe {
        OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, 0, pid as u32)
    })?;
    let modules = module_paths(pid as u32)?;
    // SAFETY: SYSTEM_INFO is plain output storage for GetSystemInfo.
    let mut system: SYSTEM_INFO = unsafe { zeroed() };
    // SAFETY: system points to initialized, writable storage.
    unsafe { GetSystemInfo(&mut system) };
    let maximum = system.lpMaximumApplicationAddress as usize;
    let mut address = 0usize;
    let mut maps = Vec::new();
    while address <= maximum {
        // SAFETY: MEMORY_BASIC_INFORMATION is a plain output structure.
        let mut info: MEMORY_BASIC_INFORMATION = unsafe { zeroed() };
        // SAFETY: the handle is live and info is an appropriately sized output buffer.
        let returned = unsafe {
            VirtualQueryEx(
                handle.0,
                address as *const _,
                &mut info,
                size_of::<MEMORY_BASIC_INFORMATION>(),
            )
        };
        if returned == 0 {
            // SAFETY: capture the error immediately after VirtualQueryEx.
            return Err(platform_error(unsafe { GetLastError() }));
        }
        let start = info.BaseAddress as usize;
        let end = start
            .checked_add(info.RegionSize)
            .ok_or(PlatformError::IoError)?;
        if end <= address {
            return Err(PlatformError::IoError);
        }
        if info.State == MEM_COMMIT {
            let path = modules.get(&(info.AllocationBase as usize)).cloned();
            maps.push((
                start as u64,
                end as u64,
                permissions(info.Protect).to_string(),
                path,
            ));
        }
        address = end;
    }
    Ok(maps)
}

pub fn list_processes() -> Result<Vec<(u32, String, String)>, PlatformError> {
    // SAFETY: a process snapshot needs no process handle or pointer inputs.
    let snapshot = Handle::new(unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) })?;
    // SAFETY: PROCESSENTRY32W is a plain Win32 output structure whose
    // fields accept zero values. dwSize must be set before enumeration.
    let mut entry: PROCESSENTRY32W = unsafe { zeroed() };
    entry.dwSize = size_of::<PROCESSENTRY32W>() as u32;
    // SAFETY: snapshot stays live and entry points to initialized storage.
    let mut available = unsafe { Process32FirstW(snapshot.0, &mut entry) };
    let mut processes = Vec::new();
    loop {
        if available == 0 {
            // SAFETY: read immediately after Process32FirstW/Process32NextW.
            let code = unsafe { GetLastError() };
            return if code == ERROR_NO_MORE_FILES {
                Ok(processes)
            } else {
                Err(platform_error(code))
            };
        }
        let name = wide_string(&entry.szExeFile);
        let path = executable_path(entry.th32ProcessID).unwrap_or_else(|| name.clone());
        processes.push((entry.th32ProcessID, name, path));
        // SAFETY: same live snapshot and initialized output storage.
        available = unsafe { Process32NextW(snapshot.0, &mut entry) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decodes_snapshot_names_without_nul_padding() {
        assert_eq!(wide_string(&[77, 84, 71, 65, 0, 88]), "MTGA");
        assert_eq!(wide_string(&[]), "");
        assert_eq!(wide_string(&[0x00e9, 0x03a9]), "\u{e9}\u{3a9}");
    }

    #[test]
    fn maps_windows_errors_to_existing_backend_contract() {
        assert!(matches!(
            platform_error(ERROR_ACCESS_DENIED),
            PlatformError::PermissionDenied
        ));
        assert!(matches!(
            platform_error(ERROR_INVALID_PARAMETER),
            PlatformError::NoProcess
        ));
        assert!(matches!(
            platform_error(ERROR_INVALID_HANDLE),
            PlatformError::NoProcess
        ));
        assert!(matches!(platform_error(12345), PlatformError::IoError));
    }

    #[test]
    fn native_snapshot_contains_this_windows_process() -> Result<(), PlatformError> {
        let processes = list_processes()?;
        let current = processes.iter().find(|row| row.0 == std::process::id());
        assert!(
            current.is_some(),
            "current process missing from the Win32 snapshot"
        );
        if let Some((_, name, path)) = current {
            let executable = std::env::current_exe().ok();
            let filename = executable.as_ref().and_then(|path| path.file_name());
            assert_eq!(Some(name.as_str()), filename.and_then(|name| name.to_str()));
            assert!(!path.is_empty());
            assert!(!name.contains('\0'));
        }
        Ok(())
    }

    #[test]
    fn reads_exact_bytes_from_this_windows_process() -> Result<(), PlatformError> {
        let data = [0u8, 1, 127, 128, 255, 42];
        let bytes = read_bytes(std::process::id() as i32, data.as_ptr() as u64, data.len())?;
        assert_eq!(bytes, data);
        Ok(())
    }

    #[test]
    fn empty_read_needs_no_process_or_address() -> Result<(), PlatformError> {
        assert!(read_bytes(-1, u64::MAX, 0)?.is_empty());
        Ok(())
    }

    #[test]
    fn invalid_process_ids_are_reported() {
        assert!(matches!(read_bytes(0, 1, 1), Err(PlatformError::NoProcess)));
        assert!(matches!(
            read_bytes(-1, 1, 1),
            Err(PlatformError::NoProcess)
        ));
    }

    #[test]
    fn invalid_and_overflowing_addresses_are_not_partial_successes() {
        let pid = std::process::id() as i32;
        assert!(matches!(
            read_bytes(pid, 0, 1),
            Err(PlatformError::Unmapped)
        ));
        assert!(matches!(
            read_bytes(pid, u64::MAX, 2),
            Err(PlatformError::Unmapped)
        ));
    }

    #[test]
    fn crossing_into_an_inaccessible_page_rejects_the_whole_read() {
        use windows_sys::Win32::System::Memory::{
            VirtualAlloc, VirtualFree, VirtualProtect, MEM_COMMIT, MEM_RELEASE, MEM_RESERVE,
            PAGE_NOACCESS, PAGE_READWRITE,
        };
        use windows_sys::Win32::System::SystemInformation::{GetSystemInfo, SYSTEM_INFO};
        // SAFETY: SYSTEM_INFO is a plain Win32 output structure.
        let mut info: SYSTEM_INFO = unsafe { zeroed() };
        // SAFETY: info points to writable, initialized storage.
        unsafe { GetSystemInfo(&mut info) };
        let page_size = info.dwPageSize as usize;
        assert!(page_size > 0);
        // SAFETY: Windows chooses an address and commits two private pages.
        let base = unsafe {
            VirtualAlloc(
                std::ptr::null(),
                page_size * 2,
                MEM_COMMIT | MEM_RESERVE,
                PAGE_READWRITE,
            )
        };
        assert!(!base.is_null());
        struct Pages(*mut std::ffi::c_void);
        impl Drop for Pages {
            fn drop(&mut self) {
                // SAFETY: this test owns the allocation; release its whole region.
                unsafe { VirtualFree(self.0, 0, MEM_RELEASE) };
            }
        }
        let _pages = Pages(base);
        let mut previous = 0u32;
        // SAFETY: the first page belongs to this test and is writable.
        unsafe { std::ptr::write_bytes(base.cast::<u8>(), 42, page_size) };
        // SAFETY: the second page is within the live, page-aligned allocation.
        let protected = unsafe {
            VirtualProtect(
                base.cast::<u8>().add(page_size).cast(),
                page_size,
                PAGE_NOACCESS,
                &mut previous,
            )
        };
        assert_ne!(protected, 0);
        assert!(matches!(
            read_bytes(std::process::id() as i32, base as u64, page_size + 1),
            Err(PlatformError::Unmapped)
        ));
    }
    #[test]
    fn normalizes_permissions_and_never_exposes_guard_pages_as_readable() {
        use windows_sys::Win32::System::Memory::{PAGE_NOACCESS, PAGE_NOCACHE};
        for (protection, expected) in [
            (PAGE_READONLY, "r--p"),
            (PAGE_READWRITE, "rw-p"),
            (PAGE_WRITECOPY, "rw-p"),
            (PAGE_EXECUTE, "--xp"),
            (PAGE_EXECUTE_READ, "r-xp"),
            (PAGE_EXECUTE_READWRITE, "rwxp"),
            (PAGE_EXECUTE_WRITECOPY, "rwxp"),
            (PAGE_NOACCESS, "---p"),
            (PAGE_READWRITE | PAGE_GUARD, "---p"),
            (PAGE_READONLY | PAGE_NOCACHE, "r--p"),
            (0, "---p"),
        ] {
            assert_eq!(permissions(protection), expected);
        }
    }

    #[test]
    fn mapped_regions_are_ordered_and_include_this_process_stack() -> Result<(), PlatformError> {
        let value = [42u8; 16];
        let address = value.as_ptr() as u64;
        let maps = list_maps(std::process::id() as i32)?;
        assert!(maps.windows(2).all(|pair| pair[0].1 <= pair[1].0));
        assert!(maps.iter().all(|region| region.0 < region.1));
        let region = maps
            .iter()
            .find(|region| region.0 <= address && address < region.1);
        assert!(region.is_some());
        if let Some(region) = region {
            assert!(region.2.starts_with("rw"));
        }
        Ok(())
    }

    #[test]
    fn mapped_executable_path_and_pe_header_are_readable() -> Result<(), PlatformError> {
        let pid = std::process::id() as i32;
        let executable = std::env::current_exe().ok();
        let maps = list_maps(pid)?;
        let image = maps.iter().find(|region| {
            region.3.as_ref().is_some_and(|path| {
                executable
                    .as_ref()
                    .is_some_and(|exe| std::path::Path::new(path) == exe)
            })
        });
        assert!(
            image.is_some(),
            "executable path missing from mapped regions"
        );
        if let Some(image) = image {
            assert_eq!(read_bytes(pid, image.0, 2)?, b"MZ");
        }
        Ok(())
    }

    #[test]
    fn map_queries_reject_invalid_process_ids() {
        assert!(matches!(list_maps(0), Err(PlatformError::NoProcess)));
        assert!(matches!(list_maps(-1), Err(PlatformError::NoProcess)));
    }
    /// Manual end-to-end check. No Scry server or database is involved.
    /// Prints aggregate counts only, never account identifiers or card lists.
    #[test]
    #[ignore = "requires MTGA running and logged in; reads the live collection without persisting it"]
    fn live_mtga_collection_read_only() -> Result<(), String> {
        use crate::read_budget::{bounded_with_deadline, WALK_READ_BUDGET, WALK_WALL_CLOCK_BUDGET};
        use std::sync::atomic::{AtomicU64, Ordering};
        use std::time::Instant;
        let processes =
            list_processes().map_err(|error| format!("process discovery: {error:?}"))?;
        let pid = processes
            .iter()
            .find(|row| row.1.eq_ignore_ascii_case("MTGA.exe"))
            .map(|row| row.0)
            .ok_or("MTGA is not running")?;
        let maps = list_maps(pid as i32).map_err(|error| format!("mapped regions: {error:?}"))?;
        let counter = AtomicU64::new(0);
        let started = Instant::now();
        let process_reader =
            ProcessReader::open(pid as i32).map_err(|error| format!("read handle: {error:?}"))?;
        let reader = bounded_with_deadline(
            &counter,
            WALK_READ_BUDGET,
            started + WALK_WALL_CLOCK_BUDGET,
            |address, length| process_reader.read_bytes(address, length).ok(),
        );
        let result = crate::walker::run::walk_collection_cached(
            pid,
            &maps,
            reader,
            || {
                crate::walker::build_hint::find_mtga_root(&maps)
                    .and_then(|root| crate::walker::build_hint::read_build_guid(&root))
            },
            None,
        );
        println!(
            "Live walk: {} reads in {} ms",
            counter.load(Ordering::Relaxed),
            started.elapsed().as_millis()
        );
        let snapshot = result.map_err(|error| format!("collection walk: {error:?}"))?;
        assert!(!snapshot.entries.is_empty(), "collection contains no cards");
        assert!(snapshot
            .entries
            .iter()
            .all(|entry| entry.key > 0 && entry.value > 0));
        assert!(snapshot.inventory.gold >= 0 && snapshot.inventory.gems >= 0);
        assert!(
            snapshot.inventory.wc_common >= 0
                && snapshot.inventory.wc_uncommon >= 0
                && snapshot.inventory.wc_rare >= 0
                && snapshot.inventory.wc_mythic >= 0
        );
        println!(
            "Collection verified: {} unique cards; build metadata present: {}",
            snapshot.entries.len(),
            snapshot.mtga_build_hint.is_some()
        );
        Ok(())
    }
    #[test]
    fn scoped_reader_supports_multiple_exact_reads() -> Result<(), PlatformError> {
        let data = [1u8, 2, 3, 4];
        let reader = ProcessReader::open(std::process::id() as i32)?;
        assert_eq!(reader.read_bytes(data.as_ptr() as u64, 2)?, [1, 2]);
        assert_eq!(reader.read_bytes(data.as_ptr() as u64 + 2, 2)?, [3, 4]);
        Ok(())
    }
}
