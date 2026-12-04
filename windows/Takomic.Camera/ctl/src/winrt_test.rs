//! `takomic-camera winrt [exclusive] [gpu]`: opens the default camera with
//! WinRT MediaCapture, the API the Windows Camera app and Teams use, and
//! reports each step. Shows where such clients fail with a virtual camera.

use windows::Media::Capture::Frames::MediaFrameReaderStartStatus;
use windows::Media::Capture::{
    MediaCapture, MediaCaptureInitializationSettings, MediaCaptureMemoryPreference,
    MediaCaptureSharingMode, StreamingCaptureMode,
};

pub fn run(exclusive: bool, gpu: bool) -> windows_core::Result<()> {
    let settings = MediaCaptureInitializationSettings::new()?;
    settings.SetStreamingCaptureMode(StreamingCaptureMode::Video)?;
    settings.SetSharingMode(if exclusive {
        MediaCaptureSharingMode::ExclusiveControl
    } else {
        MediaCaptureSharingMode::SharedReadOnly
    })?;
    settings.SetMemoryPreference(if gpu {
        MediaCaptureMemoryPreference::Auto
    } else {
        MediaCaptureMemoryPreference::Cpu
    })?;
    let mc = MediaCapture::new()?;
    println!("InitializeWithSettingsAsync (exclusive={exclusive}, gpu={gpu}) ...");
    mc.InitializeWithSettingsAsync(&settings)?.get()?;
    println!("initialized");
    let sources = mc.FrameSources()?;
    let mut chosen = None;
    for kv in sources {
        let src = kv.Value()?;
        let info = src.Info()?;
        let fmt = src.CurrentFormat()?;
        let vf = fmt.VideoFormat()?;
        println!(
            "source {} kind {:?} stream {:?} format {} {}x{}",
            kv.Key()?,
            info.SourceKind()?,
            info.MediaStreamType()?,
            fmt.Subtype()?,
            vf.Width()?,
            vf.Height()?
        );
        chosen.get_or_insert(src);
    }
    let src = chosen.expect("no frame source");
    let reader = mc.CreateFrameReaderAsync(&src)?.get()?;
    let status = reader.StartAsync()?.get()?;
    println!("reader start: {:?}", status);
    if status != MediaFrameReaderStartStatus::Success {
        return Ok(());
    }
    let mut frames = 0;
    let mut last = None;
    for _ in 0..30 {
        std::thread::sleep(std::time::Duration::from_millis(100));
        if let Ok(f) = reader.TryAcquireLatestFrame() {
            let t = f.SystemRelativeTime().ok().and_then(|t| t.Value().ok()).map(|t| t.Duration);
            if t != last {
                frames += 1;
                last = t;
            }
        }
    }
    println!("distinct frames in 3 s (sampled every 100 ms): {frames}");
    let _ = reader.StopAsync()?.get();
    Ok(())
}

/// `takomic-camera winrt-enum`: the discovery calls a camera app makes before
/// it opens anything (device list, sensor groups, video profiles, and the
/// device properties apps use to place and label a camera).
pub fn enumerate() -> windows_core::Result<()> {
    use windows::Devices::Enumeration::{DeviceClass, DeviceInformation};
    use windows::Media::Capture::Frames::MediaFrameSourceGroup;
    use windows::Media::Capture::MediaCapture;

    let t = std::time::Instant::now();
    let devices = DeviceInformation::FindAllAsyncDeviceClass(DeviceClass::VideoCapture)?.get()?;
    println!("DeviceInformation(VideoCapture): {} in {:?}", devices.Size()?, t.elapsed());
    for d in devices {
        let id = d.Id()?;
        let loc = d.EnclosureLocation().ok().map(|l| l.Panel().map(|p| p.0).unwrap_or(-1));
        println!("  name={} enabled={} default={} panel={:?}", d.Name()?, d.IsEnabled()?, d.IsDefault()?, loc);
        println!("  id={id}");
        match MediaCapture::IsVideoProfileSupported(&id) {
            Ok(true) => {
                let profiles = MediaCapture::FindAllVideoProfiles(&id)?;
                println!("  video profiles: {}", profiles.Size()?);
                for p in profiles {
                    let descs = p.SupportedRecordMediaDescription()?;
                    let list: Vec<String> = descs
                        .into_iter()
                        .map(|m| {
                            format!(
                                "{}x{}@{:.0} {}",
                                m.Width().unwrap_or(0),
                                m.Height().unwrap_or(0),
                                m.FrameRate().unwrap_or(0.0),
                                m.Subtype().unwrap_or_default()
                            )
                        })
                        .collect();
                    println!("    profile {} record: {:?}", p.Id()?, list);
                }
            }
            Ok(false) => println!("  video profiles: not supported"),
            Err(e) => println!("  IsVideoProfileSupported error {e}"),
        }
    }
    let t = std::time::Instant::now();
    let groups = MediaFrameSourceGroup::FindAllAsync()?.get()?;
    println!("MediaFrameSourceGroup: {} in {:?}", groups.Size()?, t.elapsed());
    for g in groups {
        println!("  group {} ({})", g.DisplayName()?, g.Id()?);
        for s in g.SourceInfos()? {
            println!(
                "    source kind {:?} stream {:?} device {}",
                s.SourceKind()?,
                s.MediaStreamType()?,
                s.DeviceInformation().and_then(|d| d.Name()).unwrap_or_default()
            );
        }
    }
    Ok(())
}
