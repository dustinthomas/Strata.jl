//! ShmBridge WORKER attach & publish client mirroring Strata `src/shm_protocol.jl` and `src/shm_bridge.jl`.

use std::ffi::CString;
use std::ptr::NonNull;
use std::sync::atomic::{AtomicU64, Ordering};

pub const SHM_MAGIC: u64 = 0x5347_4658_5348_4d31; // "SGFXSHM1"
pub const SHM_VERSION: u64 = 1;
pub const SHM_HEADER_BYTES: usize = 320;

const SHM_OFF_MAGIC: usize = 0;
const SHM_OFF_VERSION: usize = 8;
const SHM_OFF_TOTAL_BYTES: usize = 16;
const SHM_OFF_TRIPLE_STATE: usize = 64;
const SHM_OFF_WORKER_HB_NS: usize = 80;
const SHM_OFF_WORKER_PID: usize = 88;
const SHM_OFF_WORKER_STATUS: usize = 96;
const SHM_OFF_SPEC: usize = 256;

const SHM_SEQ_MASK: u64 = 0x1fff_ffff_ffff_ffff;
const SHM_DIRTY_BIT: u64 = 1u64 << 63;
const SHM_IDX_MASK: u64 = 3;

const SHM_MAX_SCALARS: i32 = 4096;
const SHM_MAX_SERIES: i32 = 64;
const SHM_MAX_SERIES_LEN: i32 = 1_048_576;
const SHM_MAX_TEX_DIM: i32 = 4096;
const SHM_MAX_LOG_CAP_BYTES: i32 = 1_048_576;
const SHM_MAX_CMD_RING_CAP: i32 = 4096;

pub const SHM_STATUS_READY: u64 = 1;
pub const SHM_STATUS_STOPPED: u64 = 3;

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct ShmSpec {
    pub n_scalars: i32,
    pub n_series: i32,
    pub series_len: i32,
    pub tex_w: i32,
    pub tex_h: i32,
    pub log_cap_bytes: i32,
    pub cmd_ring_cap: i32,
    pub pad: i32,
    pub table_rows: i32,
    pub table_cols: i32,
    pub table_cell_bytes: i32,
    pub rpc_slots: i32,
}

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct ShmSlotMeta {
    pub sim_time: f64,
    pub step_count: i64,
    pub series_valid_len: i32,
    pub tex_valid: i32,
    pub flags: u64,
}

#[derive(Clone, Copy, Debug)]
pub struct ShmLayout {
    pub total_bytes: usize,
    pub slot_offsets: [usize; 3],
    pub meta_rel: usize,
    pub scalars_rel: usize,
    pub xs_rel: usize,
    pub ys_rel: usize,
    #[allow(dead_code)]
    pub ys_stride: usize,
    pub tex_rel: usize,
}

#[inline]
const fn checked_align64(n: usize) -> Option<usize> {
    match n.checked_add(63) {
        Some(s) => Some(s & !63),
        None => None,
    }
}

#[inline]
fn checked_table_cell_stride(cell_bytes: i32) -> Option<usize> {
    if cell_bytes < 0 {
        return None;
    }
    let cb = cell_bytes as usize;
    cb.checked_add(7).map(|s| s & !3)
}

#[inline]
fn valid_v1_spec(spec: &ShmSpec) -> bool {
    (1..=SHM_MAX_SCALARS).contains(&spec.n_scalars)
        && (0..=SHM_MAX_SERIES).contains(&spec.n_series)
        && (1..=SHM_MAX_SERIES_LEN).contains(&spec.series_len)
        && (1..=SHM_MAX_TEX_DIM).contains(&spec.tex_w)
        && (1..=SHM_MAX_TEX_DIM).contains(&spec.tex_h)
        && (256..=SHM_MAX_LOG_CAP_BYTES).contains(&spec.log_cap_bytes)
        && (8..=SHM_MAX_CMD_RING_CAP).contains(&spec.cmd_ring_cap)
        && (spec.cmd_ring_cap & (spec.cmd_ring_cap - 1)) == 0
        && (spec.log_cap_bytes & (spec.log_cap_bytes - 1)) == 0
}

#[inline]
fn valid_v2_spec(spec: &ShmSpec) -> bool {
    if !(0..=4096).contains(&spec.table_rows)
        || !(0..=64).contains(&spec.table_cols)
        || !(0..=256).contains(&spec.rpc_slots)
    {
        return false;
    }
    if spec.table_rows > 0 && spec.table_cols > 0 {
        (8..=256).contains(&spec.table_cell_bytes)
    } else {
        (0..=256).contains(&spec.table_cell_bytes)
    }
}

pub fn compute_shm_layout(spec: &ShmSpec) -> Option<ShmLayout> {
    if !valid_v1_spec(spec) || !valid_v2_spec(spec) {
        return None;
    }
    let cmd_off = checked_align64(SHM_HEADER_BYTES)?;
    let cmd_bytes = (spec.cmd_ring_cap as usize).checked_mul(64)?;
    let log_off = checked_align64(cmd_off.checked_add(cmd_bytes)?)?;
    let slots_base = checked_align64(log_off.checked_add(spec.log_cap_bytes as usize)?)?;

    let meta_rel = 0usize;
    let scalars_rel = checked_align64(std::mem::size_of::<ShmSlotMeta>())?;
    let xs_rel = checked_align64(scalars_rel.checked_add((spec.n_scalars as usize).checked_mul(8)?)?)?;
    let ys_stride = checked_align64((spec.series_len as usize).checked_mul(8)?)?;
    let ys_rel = checked_align64(xs_rel.checked_add(ys_stride)?)?;
    let tex_rel = checked_align64(ys_rel.checked_add((spec.n_series as usize).checked_mul(ys_stride)?)?)?;
    let tex_bytes = (spec.tex_w as usize)
        .checked_mul(spec.tex_h as usize)?
        .checked_mul(4)?;
    let slot_stride = checked_align64(tex_rel.checked_add(tex_bytes)?)?;

    let s1 = slots_base;
    let s2 = s1.checked_add(slot_stride)?;
    let s3 = s2.checked_add(slot_stride)?;
    let mut cur_end = checked_align64(s3.checked_add(slot_stride)?)?;

    if spec.table_rows > 0 && spec.table_cols > 0 {
        let cells = (spec.table_rows as usize).checked_mul(spec.table_cols as usize)?;
        let stride = checked_table_cell_stride(spec.table_cell_bytes)?;
        let table_bytes = cells.checked_mul(stride)?;
        cur_end = checked_align64(cur_end.checked_add(table_bytes)?)?;
    }
    if spec.rpc_slots > 0 {
        let rpc_bytes = (spec.rpc_slots as usize).checked_mul(64)?;
        cur_end = checked_align64(cur_end.checked_add(rpc_bytes)?)?;
    }

    Some(ShmLayout {
        total_bytes: cur_end,
        slot_offsets: [s1, s2, s3],
        meta_rel,
        scalars_rel,
        xs_rel,
        ys_rel,
        ys_stride,
        tex_rel,
    })
}

pub fn mono_ns() -> u64 {
    let mut ts = libc::timespec {
        tv_sec: 0,
        tv_nsec: 0,
    };
    unsafe {
        libc::clock_gettime(libc::CLOCK_MONOTONIC, &mut ts);
    }
    (ts.tv_sec as u64) * 1_000_000_000 + (ts.tv_nsec as u64)
}

pub struct ShmWorker {
    base: NonNull<u8>,
    mapped_bytes: usize,
    fd: libc::c_int,
    pub spec: ShmSpec,
    pub layout: ShmLayout,
    write_idx: usize, // 0-based (0, 1, 2); matches Julia write_idx - 1
    prod_seq: u64,
}

impl ShmWorker {
    pub fn attach(name: &str) -> Result<Self, String> {
        let norm = if name.starts_with('/') {
            name.to_string()
        } else {
            format!("/{name}")
        };
        let cname = CString::new(norm.clone()).map_err(|_| "invalid shm name".to_string())?;
        let fd = unsafe { libc::shm_open(cname.as_ptr(), libc::O_RDWR, 0) };
        if fd < 0 {
            return Err(format!(
                "shm_open({norm}) failed: {} (is the Strata viewer running?)",
                std::io::Error::last_os_error()
            ));
        }

        let mut st: libc::stat = unsafe { std::mem::zeroed() };
        if unsafe { libc::fstat(fd, &mut st) } != 0 {
            unsafe { libc::close(fd) };
            return Err("fstat failed on shm fd".to_string());
        }
        let euid = unsafe { libc::geteuid() };
        if st.st_uid != euid || (st.st_mode & 0o077) != 0 {
            unsafe { libc::close(fd) };
            return Err("shm object ownership or permissions check failed".to_string());
        }
        if st.st_size < 0 || (st.st_size as usize) < SHM_HEADER_BYTES {
            unsafe { libc::close(fd) };
            return Err("shm object smaller than 320B header".to_string());
        }
        let st_size = st.st_size as usize;

        let hdr = unsafe {
            libc::mmap(
                std::ptr::null_mut(),
                SHM_HEADER_BYTES,
                libc::PROT_READ | libc::PROT_WRITE,
                libc::MAP_SHARED,
                fd,
                0,
            )
        };
        if hdr == libc::MAP_FAILED || hdr.is_null() {
            unsafe { libc::close(fd) };
            return Err("mmap header failed".to_string());
        }

        let hdr_u8 = hdr as *const u8;
        let magic = unsafe { (&*(hdr_u8.add(SHM_OFF_MAGIC) as *const AtomicU64)).load(Ordering::Acquire) };
        let version = unsafe { std::ptr::read_unaligned(hdr_u8.add(SHM_OFF_VERSION) as *const u64) };
        let total_bytes = unsafe { std::ptr::read_unaligned(hdr_u8.add(SHM_OFF_TOTAL_BYTES) as *const u64) };
        let spec = unsafe { std::ptr::read_unaligned(hdr_u8.add(SHM_OFF_SPEC) as *const ShmSpec) };

        let layout = match compute_shm_layout(&spec) {
            Some(l) if magic == SHM_MAGIC && version == SHM_VERSION && (total_bytes as usize) >= l.total_bytes => l,
            _ => {
                unsafe {
                    libc::munmap(hdr, SHM_HEADER_BYTES);
                    libc::close(fd);
                }
                return Err("invalid Strata ShmBridge header".to_string());
            }
        };

        if st_size < layout.total_bytes {
            unsafe {
                libc::munmap(hdr, SHM_HEADER_BYTES);
                libc::close(fd);
            }
            return Err("shm backing smaller than computed layout".to_string());
        }

        unsafe { libc::munmap(hdr, SHM_HEADER_BYTES) };
        let full = unsafe {
            libc::mmap(
                std::ptr::null_mut(),
                layout.total_bytes,
                libc::PROT_READ | libc::PROT_WRITE,
                libc::MAP_SHARED,
                fd,
                0,
            )
        };
        if full == libc::MAP_FAILED || full.is_null() {
            unsafe { libc::close(fd) };
            return Err("mmap full failed".to_string());
        }

        Ok(Self {
            base: NonNull::new(full as *mut u8).unwrap(),
            mapped_bytes: layout.total_bytes,
            fd,
            spec,
            layout,
            write_idx: 0, // Julia write_idx starts at 1 (0-based 0)
            prod_seq: 0,
        })
    }

    #[inline]
    fn slot_ptr(&self) -> *mut u8 {
        unsafe { self.base.as_ptr().add(self.layout.slot_offsets[self.write_idx]) }
    }

    pub fn write_frame(
        &mut self,
        frame_seq: u64,
        sim_time: f64,
        xs: &[f64],
        ys: &[f64],
        tex_w: u32,
        tex_h: u32,
        tex_argb: &[u8],
    ) {
        let base_slot = self.slot_ptr();
        let slen = self.spec.series_len as usize;
        let valid = xs.len().min(ys.len()).min(slen);

        let n_sc = self.spec.n_scalars as usize;
        let scalars = unsafe {
            std::slice::from_raw_parts_mut(base_slot.add(self.layout.scalars_rel) as *mut f64, n_sc)
        };
        if n_sc >= 1 {
            scalars[0] = frame_seq as f64;
        }
        if n_sc >= 2 {
            scalars[1] = sim_time;
        }
        if n_sc >= 3 {
            scalars[2] = valid as f64;
        }
        if n_sc >= 4 {
            scalars[3] = ys.first().copied().unwrap_or(0.0);
        }

        let dst_xs = unsafe {
            std::slice::from_raw_parts_mut(base_slot.add(self.layout.xs_rel) as *mut f64, slen)
        };
        dst_xs[..valid].copy_from_slice(&xs[..valid]);
        if self.spec.n_series >= 1 {
            let dst_ys = unsafe {
                std::slice::from_raw_parts_mut(base_slot.add(self.layout.ys_rel) as *mut f64, slen)
            };
            dst_ys[..valid].copy_from_slice(&ys[..valid]);
        }

        let expected_tex_bytes = (self.spec.tex_w as usize) * (self.spec.tex_h as usize) * 4;
        let dims_match = tex_w == self.spec.tex_w as u32
            && tex_h == self.spec.tex_h as u32
            && tex_argb.len() == expected_tex_bytes;
        let tex_valid = if dims_match {
            let dst_tex = unsafe {
                std::slice::from_raw_parts_mut(
                    base_slot.add(self.layout.tex_rel),
                    expected_tex_bytes,
                )
            };
            dst_tex.copy_from_slice(tex_argb);
            1i32
        } else {
            0i32
        };

        let meta = ShmSlotMeta {
            sim_time,
            step_count: frame_seq as i64,
            series_valid_len: valid as i32,
            tex_valid,
            flags: 0,
        };
        unsafe {
            std::ptr::write(base_slot.add(self.layout.meta_rel) as *mut ShmSlotMeta, meta);
        }
    }

    pub fn publish(&mut self) -> u64 {
        let next_seq = (self.prod_seq + 1) & SHM_SEQ_MASK;
        self.prod_seq = next_seq;
        let new_val = SHM_DIRTY_BIT | (next_seq << 2) | (self.write_idx as u64);
        let state_atomic = unsafe { &*(self.base.as_ptr().add(SHM_OFF_TRIPLE_STATE) as *const AtomicU64) };
        let old_val = state_atomic.swap(new_val, Ordering::SeqCst);
        self.write_idx = (old_val & SHM_IDX_MASK) as usize;
        next_seq
    }

    pub fn heartbeat(&self, status: u64) {
        let pid = unsafe { libc::getpid() } as u64;
        let now = mono_ns();
        unsafe {
            (&*(self.base.as_ptr().add(SHM_OFF_WORKER_PID) as *const AtomicU64))
                .store(pid, Ordering::Release);
            (&*(self.base.as_ptr().add(SHM_OFF_WORKER_STATUS) as *const AtomicU64))
                .store(status, Ordering::Release);
            (&*(self.base.as_ptr().add(SHM_OFF_WORKER_HB_NS) as *const AtomicU64))
                .store(now, Ordering::Release);
        }
    }
}

impl Drop for ShmWorker {
    fn drop(&mut self) {
        unsafe {
            libc::munmap(self.base.as_ptr() as *mut libc::c_void, self.mapped_bytes);
            libc::close(self.fd);
        }
    }
}
