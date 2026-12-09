mod shm;

pub mod pb {
    tonic::include_proto!("strata.grpcdoc.v1");
}

use pb::frame_stream_client::FrameStreamClient;
use pb::SubscribeRequest;
use shm::{ShmWorker, SHM_STATUS_READY, SHM_STATUS_STOPPED};

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut endpoint = String::from("http://127.0.0.1:50061");
    let mut shm_name = String::from("/strata_grpc_example");
    let mut target_fps: u32 = 60;

    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        if arg == "--endpoint" {
            if let Some(v) = args.next() {
                endpoint = v;
            }
        } else if let Some(v) = arg.strip_prefix("--endpoint=") {
            endpoint = v.to_string();
        } else if arg == "--shm" {
            if let Some(v) = args.next() {
                shm_name = v;
            }
        } else if let Some(v) = arg.strip_prefix("--shm=") {
            shm_name = v.to_string();
        } else if arg == "--fps" {
            if let Some(v) = args.next() {
                if let Ok(fps) = v.parse::<u32>() {
                    target_fps = fps;
                }
            }
        } else if let Some(v) = arg.strip_prefix("--fps=") {
            if let Ok(fps) = v.parse::<u32>() {
                target_fps = fps;
            }
        }
    }

    let mut worker = ShmWorker::attach(&shm_name)?;
    worker.heartbeat(SHM_STATUS_READY);

    let mut client = FrameStreamClient::connect(endpoint.clone()).await?;
    let req = SubscribeRequest {
        target_fps,
        point_count: worker.spec.series_len as u32,
        tex_w: worker.spec.tex_w as u32,
        tex_h: worker.spec.tex_h as u32,
    };
    let mut stream = client.subscribe_frames(req).await?.into_inner();
    eprintln!("grpc-shm-client connected to {endpoint}, publishing to {shm_name}");

    while let Some(chunk) = stream.message().await? {
        worker.write_frame(
            chunk.frame_seq,
            chunk.sim_time,
            &chunk.xs,
            &chunk.ys,
            chunk.tex_w,
            chunk.tex_h,
            &chunk.tex_argb,
        );
        worker.publish();
        worker.heartbeat(SHM_STATUS_READY);
    }

    worker.heartbeat(SHM_STATUS_STOPPED);
    Ok(())
}
