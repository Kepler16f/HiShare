use std::path::{Path, PathBuf};
use std::process::Command;

fn find_msvc_rc(target_arch: &str) -> Option<PathBuf> {
    if let Ok(explicit) = std::env::var("HISHARE_RC") {
        let p = PathBuf::from(explicit.trim());
        if p.is_file() {
            return Some(p);
        }
    }

    if Command::new("rc.exe")
        .arg("/?")
        .output()
        .is_ok()
    {
        return Some(PathBuf::from("rc.exe"));
    }

    let sdk_arch = match target_arch {
        "aarch64" => "arm64",
        "x86_64" => "x64",
        "x86" => "x86",
        _ => "arm64",
    };

    let kits_bin = Path::new(r"C:\Program Files (x86)\Windows Kits\10\bin");
    if let Ok(entries) = std::fs::read_dir(kits_bin) {
        let mut versions: Vec<PathBuf> = entries
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| p.is_dir())
            .collect();
        versions.sort();
        versions.reverse();

        for ver in versions {
            let candidate = ver.join(sdk_arch).join("rc.exe");
            if candidate.is_file() {
                return Some(candidate);
            }
            let fallback_x64 = ver.join("x64").join("rc.exe");
            if fallback_x64.is_file() {
                return Some(fallback_x64);
            }
        }
    }

    None
}

fn compile_rc_msvc(rc_exe: &Path, bin: &str, rc_path: &Path, out_dir: &Path) {
    let res = out_dir.join(format!("{bin}.res"));
    let result = Command::new(rc_exe)
        .args(["/nologo", "/c65001", "/I", ".", "/fo"])
        .arg(&res)
        .arg(rc_path)
        .status();

    match result {
        Ok(status) if status.success() => {
            println!("cargo:rustc-link-arg-bin={bin}={}", res.display());
        }
        Ok(status) => println!(
            "cargo:warning=rc.exe 处理 {} 退出码 {status}，{bin}.exe 不带图标/版本资源",
            rc_path.display()
        ),
        Err(e) => println!(
            "cargo:warning=调用 rc.exe 失败（{e}），{bin}.exe 不带图标/版本资源"
        ),
    }
}

fn compile_rc_windres(windres: &str, bin: &str, rc_path: &Path, out_dir: &Path) {
    let obj = out_dir.join(format!("{bin}.res.o"));
    let result = Command::new(windres)
        .args(["--codepage=65001", "-i"])
        .arg(rc_path)
        .arg("-o")
        .arg(&obj)
        .arg("--output-format=coff")
        .status();

    match result {
        Ok(status) if status.success() => {
            println!("cargo:rustc-link-arg-bin={bin}={}", obj.display());
        }
        Ok(status) => println!(
            "cargo:warning=windres 处理 {} 退出码 {status}，{bin}.exe 不带图标/版本资源",
            rc_path.display()
        ),
        Err(e) => println!(
            "cargo:warning=找不到 windres（{e}），{bin}.exe 不带图标/版本资源"
        ),
    }
}

fn main() {
    println!("cargo:rerun-if-changed=assets/hishare.rc");
    println!("cargo:rerun-if-changed=assets/hishare-cli.rc");
    println!("cargo:rerun-if-changed=assets/hishare.ico");
    println!("cargo:rerun-if-env-changed=HISHARE_WINDRES");
    println!("cargo:rerun-if-env-changed=HISHARE_RC");

    let Ok(out_dir_str) = std::env::var("OUT_DIR") else {
        return;
    };
    if out_dir_str.is_empty() {
        return;
    }
    let out_dir = PathBuf::from(out_dir_str);

    let target_env = std::env::var("CARGO_CFG_TARGET_ENV").unwrap_or_default();
    let target_arch = std::env::var("CARGO_CFG_TARGET_ARCH").unwrap_or_default();

    let jobs: [(&str, &str); 2] = [
        ("hishare", "assets/hishare.rc"),
        ("hishare-cli", "assets/hishare-cli.rc"),
    ];

    if target_env == "msvc" {
        if let Some(rc_exe) = find_msvc_rc(&target_arch) {
            for (bin, rc) in jobs {
                let rc_path = Path::new(rc);
                if !rc_path.exists() {
                    println!("cargo:warning=缺少 {rc}，{bin}.exe 不带图标/版本资源");
                    continue;
                }
                compile_rc_msvc(&rc_exe, bin, rc_path, &out_dir);
            }
            return;
        }
        println!("cargo:warning=未找到 Windows SDK rc.exe，尝试回退 windres");
    }

    let windres = std::env::var("HISHARE_WINDRES")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| "windres".to_string());

    for (bin, rc) in jobs {
        let rc_path = Path::new(rc);
        if !rc_path.exists() {
            println!("cargo:warning=缺少 {rc}，{bin}.exe 不带图标/版本资源");
            continue;
        }
        compile_rc_windres(&windres, bin, rc_path, &out_dir);
    }
}
