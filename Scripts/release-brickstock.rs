//! Builds the BrickStock Mac download and the source that goes with it (GPL-3 §6). The app is built from
//! the source archive itself, so the two can't drift. Publishes nothing and changes no version number.
//!
//!     rustc --edition 2024 Scripts/release-brickstock.rs -o /tmp/release-brickstock
//!     /tmp/release-brickstock [--notarize]      # from the repo root, clean tree
//!
//! Needs Xcode's account for Developer ID signing; --notarize reads ~/.config/appstoreconnect/config.json.

use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::{env, fs};

const RESOLVED: &str = "BrickHub.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved";

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;

fn main() {
    if let Err(error) = release() {
        eprintln!("release-brickstock: {error}");
        std::process::exit(1);
    }
}

fn release() -> Result<()> {
    let notarize = match env::args().nth(1).as_deref() {
        None => false,
        Some("--notarize") => true,
        Some(other) => return Err(format!("unknown argument {other}").into()),
    };
    let repo = env::current_dir()?;
    if !capture(&repo, "git", &["status", "--porcelain"])?.is_empty() {
        return Err("commit first: the source archive is HEAD".into());
    }
    let home = env::var("HOME")?;
    let commit = capture(&repo, "git", &["rev-parse", "HEAD"])?;
    let out = Path::new(&home).join("Library/Caches/agent-scratch/BrickHub/release").join(&commit[..7]);
    let _ = fs::remove_dir_all(&out);
    let stage = out.join("BrickStock-source");
    fs::create_dir_all(&stage)?;

    // The app and every package at its pinned revision, side by side.
    export_source(&repo, &commit, &stage.join("Brick-Hub"))?;
    let resolved = repo.join(RESOLVED);
    let mut packages = Vec::new();
    for index in 0.. {
        let pin = |key: &str| {
            let path = format!("pins.{index}.{key}");
            capture(&repo, "plutil", &["-extract", &path, "raw", "-o", "-", text(&resolved)?])
        };
        let Ok(url) = pin("location") else { break };
        let revision = pin("state.revision")?;
        let name = url.trim_end_matches(".git").rsplit('/').next().unwrap_or_default().to_string();
        let clone = out.join("clones").join(&name);
        run(&repo, "git", &["clone", "--quiet", &url, text(&clone)?])?;
        export_source(&clone, &revision, &stage.join(&name))?;
        packages.push((name, url, revision));
    }
    if !packages.iter().any(|p| p.0 == "BrickStoreKit") {
        return Err("BrickStoreKit isn't pinned in Package.resolved".into());
    }
    use_local_packages(&stage.join("Brick-Hub/BrickHub.xcodeproj/project.pbxproj"), &packages)?;
    fs::write(stage.join("BUILDING.md"), building(&commit, &packages))?;
    run(&out, "tar", &["-czf", "source.tar.gz", "BrickStock-source"])?;

    // Build what the archive holds, not the working copy.
    let unpacked = out.join("build");
    fs::create_dir_all(&unpacked)?;
    run(&unpacked, "tar", &["-xzf", "../source.tar.gz"])?;
    let project = unpacked.join("BrickStock-source/Brick-Hub");
    let archive = out.join("BrickStock.xcarchive");
    let cloned = out.join("remote-packages");
    run(&project, "xcodebuild", &[
        "archive", "-quiet", "-project", "BrickHub.xcodeproj", "-scheme", "BrickStock",
        "-destination", "generic/platform=macOS", "-archivePath", text(&archive)?,
        "-clonedSourcePackagesDirPath", text(&cloned)?, "-allowProvisioningUpdates",
    ])?;
    if fs::read_dir(cloned.join("checkouts")).is_ok_and(|mut entries| entries.next().is_some()) {
        return Err("the build fetched a package the source archive doesn't provide".into());
    }

    let options = out.join("export.plist");
    fs::write(&options, concat!(
        r#"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>"#,
        "<key>method</key><string>developer-id</string><key>teamID</key><string>VA3SY54YU8</string>",
        "</dict></plist>",
    ))?;
    run(&out, "xcodebuild", &[
        "-exportArchive", "-quiet", "-archivePath", text(&archive)?, "-exportOptionsPlist", text(&options)?,
        "-exportPath", "export", "-allowProvisioningUpdates",
    ])?;

    let app = out.join("export/BrickStock.app");
    let info = |key: &str| capture(&app, "plutil", &["-extract", key, "raw", "-o", "-", "Contents/Info.plist"]);
    let (identifier, version, build) =
        (info("CFBundleIdentifier")?, info("CFBundleShortVersionString")?, info("CFBundleVersion")?);
    if identifier != "com.256arts.brickstock" {
        return Err(format!("built {identifier}, not BrickStock").into());
    }
    for file in ["COPYING-GPL-3.0.txt", "Credits.rtf"] {
        if !app.join("Contents/Resources").join(file).exists() {
            return Err(format!("the app is missing {file}").into());
        }
    }
    let symbols = archive.join("dSYMs/BrickStock.app.dSYM/Contents/Resources/DWARF/BrickStock");
    if !capture(&out, "nm", &[text(&symbols)?])?.contains("BrickStoreKit") {
        return Err("BrickStoreKit isn't linked".into());
    }
    if Command::new("grep").args(["-raqF", &home]).arg(&app).status()?.success() {
        return Err("the app contains a path from this Mac".into());
    }
    run(&out, "codesign", &["--verify", "--deep", "--strict", text(&app)?])?;

    let zip = out.join("BrickStock.app.zip");
    let compress = || run(&out, "ditto", &["-c", "-k", "--keepParent", text(&app)?, text(&zip)?]);
    if notarize {
        compress()?;
        submit(&out, &zip, &home)?;
        run(&out, "xcrun", &["stapler", "staple", text(&app)?])?;
    }
    compress()?;
    if notarize {
        gatekeeper(&out, &zip)?;
    }
    let source = format!("BrickStock-{version}-{build}-source.tar.gz");
    fs::rename(out.join("source.tar.gz"), out.join(&source))?;
    let sums = capture(&out, "shasum", &["-a", "256", "BrickStock.app.zip", &source])?;
    fs::write(out.join("SHA256SUMS"), format!("{sums}\n"))?;

    let state = if notarize { "notarized" } else { "NOT notarized" };
    println!("BrickStock {version} ({build}), {state}, from {commit}\n{}\n{sums}", out.display());
    Ok(())
}

fn submit(out: &Path, zip: &Path, home: &str) -> Result<()> {
    let config = format!("{home}/.config/appstoreconnect/config.json");
    let value = |key: &str| capture(out, "plutil", &["-extract", key, "raw", "-o", "-", &config]);
    let (issuer, key_id) = (value("issuer_id")?, value("key_id")?);
    let key = value("key_path")?.replacen('~', home, 1);
    let auth = ["--key", &key, "--key-id", &key_id, "--issuer", &issuer];
    let mut arguments = vec!["notarytool", "submit", text(zip)?, "--wait"];
    arguments.extend(auth);
    let report = capture(out, "xcrun", &arguments)?;
    println!("{report}");
    if !report.contains("status: Accepted") {
        return Err("notarization was rejected; see `xcrun notarytool log <id>`".into());
    }
    Ok(())
}

/// Assesses the zip as a browser download would arrive: unpacked and quarantined.
fn gatekeeper(out: &Path, zip: &Path) -> Result<()> {
    let folder = out.join("gatekeeper");
    run(out, "ditto", &["-x", "-k", text(zip)?, text(&folder)?])?;
    run(&folder, "xattr", &["-r", "-w", "com.apple.quarantine", "0081;00000000;Safari;", "BrickStock.app"])?;
    run(&folder, "xcrun", &["stapler", "validate", "BrickStock.app"])?;
    let output = Command::new("spctl").args(["-a", "-vv", "-t", "exec", "BrickStock.app"])
        .current_dir(&folder).output()?;
    let verdict = String::from_utf8_lossy(&output.stderr);
    print!("{verdict}");
    if !output.status.success() || !verdict.contains("Notarized Developer ID") {
        return Err("Gatekeeper rejected the download".into());
    }
    Ok(())
}

fn export_source(repo: &Path, revision: &str, destination: &Path) -> Result<()> {
    fs::create_dir_all(destination)?;
    let mut git = Command::new("git").args(["archive", revision]).current_dir(repo).stdout(Stdio::piped()).spawn()?;
    let pipe = git.stdout.take().ok_or("no output from git archive")?;
    let tar = Command::new("tar").args(["-x", "-C"]).arg(destination).stdin(pipe).status()?;
    if !git.wait()?.success() || !tar.success() {
        return Err(format!("couldn't export {revision} from {}", repo.display()).into());
    }
    Ok(())
}

/// Adds the sibling folders to the project, which overrides the remote packages of the same name.
fn use_local_packages(project: &Path, packages: &[(String, String, String)]) -> Result<()> {
    let mut source = fs::read_to_string(project)?;
    let (mut references, mut children) = (String::new(), String::new());
    for (index, (name, ..)) in packages.iter().enumerate() {
        let id = format!("5011CE00000000000000{index:04}");
        references += &format!(
            "\t\t{id} = {{isa = PBXFileReference; lastKnownFileType = wrapper; name = {name}; \
             path = ../{name}; sourceTree = SOURCE_ROOT; }};\n"
        );
        children += &format!("\n\t\t\t\t{id},");
    }
    let section = "/* Begin PBXFileReference section */\n";
    let group = "000000000000000000000001 = {\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (";
    for (anchor, addition) in [(section, references), (group, children)] {
        let end = source.find(anchor).ok_or("the project layout changed")? + anchor.len();
        source.insert_str(end, &addition);
    }
    fs::write(project, source)?;
    Ok(())
}

fn building(commit: &str, packages: &[(String, String, String)]) -> String {
    let list: String = packages.iter().map(|(name, url, revision)| format!("- {name}: {url} at {revision}\n")).collect();
    format!(
        "# BrickStock source\n\n\
         The complete source of the BrickStock Mac download, GPL-3.0 (Brick-Hub/Targets/BrickStock/COPYING-GPL-3.0.txt).\n\n\
         - Brick-Hub: https://github.com/256Arts/Brick-Hub at {commit}\n{list}\n\
         The only change from those revisions: Brick-Hub's project also lists the sibling folders as local\n\
         packages, so it builds from these copies.\n\n\
         ## Build\n\n\
         On an Apple silicon Mac with Xcode 27 (the release used `xcodebuild archive` with this scheme):\n\n\
         ```sh\n\
         cd Brick-Hub\n\
         xcodebuild build -project BrickHub.xcodeproj -scheme BrickStock -configuration Release \\\n  \
         -destination 'generic/platform=macOS' -derivedDataPath ../DerivedData CODE_SIGNING_ALLOWED=NO\n```\n\n\
         To run your own copy with sandbox and iCloud, open the project, choose your team and change the\n\
         BrickStock target's bundle identifier and ICLOUD_CONTAINER, then run the BrickStock scheme.\n\n\
         BrickHub/PartArt.bin is generated by Brick-Hub/Scripts/generate-part-art.py from the LDraw Parts\n\
         Library; BrickKit's RebrickableMapping.json.xz by BrickKit/Scripts/generate-rebrickable-mapping.py.\n"
    )
}

fn text(path: &Path) -> Result<&str> {
    path.to_str().ok_or_else(|| format!("path isn't UTF-8: {}", PathBuf::from(path).display()).into())
}

fn run(directory: &Path, program: &str, arguments: &[&str]) -> Result<()> {
    let status = Command::new(program).args(arguments).current_dir(directory).status()?;
    if !status.success() {
        return Err(format!("{program} failed ({status})").into());
    }
    Ok(())
}

fn capture(directory: &Path, program: &str, arguments: &[&str]) -> Result<String> {
    let output = Command::new(program).args(arguments).current_dir(directory).output()?;
    if !output.status.success() {
        let error = String::from_utf8_lossy(&output.stderr);
        return Err(format!("{program} failed: {error}").into());
    }
    Ok(String::from_utf8_lossy(&output.stdout).trim().to_string())
}
