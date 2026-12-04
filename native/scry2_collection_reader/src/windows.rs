//! Windows backend. Process discovery is implemented first; memory reads
//! and mapped-region enumeration remain explicitly unavailable.

use std::mem::{size_of, zeroed};
use windows_sys::Win32::Foundation::{
    CloseHandle, GetLastError, ERROR_ACCESS_DENIED, ERROR_INVALID_HANDLE, ERROR_INVALID_PARAMETER,
    ERROR_NO_MORE_FILES, HANDLE, INVALID_HANDLE_VALUE,
};
use windows_sys::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS,
};
use windows_sys::Win32::System::Threading::{
    OpenProcess, QueryFullProcessImageNameW, PROCESS_QUERY_LIMITED_INFORMATION,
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

pub fn read_bytes(_pid: i32, _addr: u64, _size: usize) -> Result<Vec<u8>, PlatformError> {
    Err(PlatformError::NotImplemented)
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
    fn unimplemented_memory_operations_stay_explicit() {
        assert!(matches!(
            read_bytes(1, 0, 1),
            Err(PlatformError::NotImplemented)
        ));
        assert!(matches!(list_maps(1), Err(PlatformError::NotImplemented)));
    }
}
