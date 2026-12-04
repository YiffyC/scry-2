//! Windows backend. Process discovery and exact memory reads are available;
//! mapped-region enumeration remains explicitly unavailable.

use std::mem::{size_of, zeroed};
use windows_sys::Win32::Foundation::{
    CloseHandle, GetLastError, ERROR_ACCESS_DENIED, ERROR_INVALID_ADDRESS, ERROR_INVALID_HANDLE,
    ERROR_INVALID_PARAMETER, ERROR_NOACCESS, ERROR_NO_MORE_FILES, ERROR_PARTIAL_COPY, HANDLE,
    INVALID_HANDLE_VALUE,
};
use windows_sys::Win32::System::Diagnostics::Debug::ReadProcessMemory;
use windows_sys::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS,
};
use windows_sys::Win32::System::Threading::{
    OpenProcess, QueryFullProcessImageNameW, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_VM_READ,
};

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

pub fn read_bytes(pid: i32, addr: u64, size: usize) -> Result<Vec<u8>, PlatformError> {
    // Match the Linux contract: an empty read requires no process access.
    if size == 0 {
        return Ok(Vec::new());
    }
    if pid <= 0 {
        return Err(PlatformError::NoProcess);
    }
    let address = usize::try_from(addr).map_err(|_| PlatformError::Unmapped)?;
    address.checked_add(size).ok_or(PlatformError::Unmapped)?;
    // SAFETY: request read-only memory access, without inheriting the handle.
    let handle = Handle::new(unsafe { OpenProcess(PROCESS_VM_READ, 0, pid as u32) })?;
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
            handle.0,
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

pub fn list_maps(_pid: i32) -> Result<Vec<MapEntry>, PlatformError> {
    Err(PlatformError::NotImplemented)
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
    fn mapped_regions_remain_explicitly_unimplemented() {
        assert!(matches!(list_maps(1), Err(PlatformError::NotImplemented)));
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
}
