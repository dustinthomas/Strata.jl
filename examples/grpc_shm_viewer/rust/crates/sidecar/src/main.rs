use std::net::SocketAddr;
use std::pin::Pin;
use std::time::{Duration, Instant};

use tokio::sync::mpsc;
use tonic::transport::Server;
use tonic::{Request, Response, Status};

pub mod pb {
    tonic::include_proto!("strata.grpcdoc.v1");
}

use pb::frame_stream_server::{FrameStream, FrameStreamServer};
use pb::{FrameChunk, SubscribeRequest};

#[derive(Default)]
struct SyntheticFrameService;

#[tonic::async_trait]
impl FrameStream for SyntheticFrameService {
    type SubscribeFramesStream =
        Pin<Box<dyn tonic::codegen::tokio_stream::Stream<Item = Result<FrameChunk, Status>> + Send>>;

    async fn subscribe_frames(
        &self,
        request: Request<SubscribeRequest>,
    ) -> Result<Response<Self::SubscribeFramesStream>, Status> {
        let req = request.into_inner();
        let fps = req.target_fps.clamp(1, 240);
        let point_count = req.point_count.clamp(16, 256) as usize;
        let tex_w: u32 = if req.tex_w == 0 { 128 } else { req.tex_w.clamp(16, 512) };
        let tex_h: u32 = if req.tex_h == 0 { 128 } else { req.tex_h.clamp(16, 512) };

        let (tx, rx) = mpsc::channel::<Result<FrameChunk, Status>>(4);
        tokio::spawn(async move {
            let period = Duration::from_secs_f64(1.0 / f64::from(fps));
            let t0 = Instant::now();
            let mut seq: u64 = 1;
            let mut interval = tokio::time::interval(period);
            interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);

            loop {
                interval.tick().await;
                let sim_time = t0.elapsed().as_secs_f64();
                let chunk = build_synthetic_frame(seq, sim_time, point_count, tex_w, tex_h);
                if tx.send(Ok(chunk)).await.is_err() {
                    break;
                }
                seq = seq.wrapping_add(1);
            }
        });

        let stream = tonic::codegen::tokio_stream::StreamExt::map(
            UnboundedLikeReceiver(rx),
            |item| item,
        );
        Ok(Response::new(Box::pin(stream)))
    }
}

struct UnboundedLikeReceiver<T>(mpsc::Receiver<T>);

impl<T> tonic::codegen::tokio_stream::Stream for UnboundedLikeReceiver<T> {
    type Item = T;
    fn poll_next(
        mut self: Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
    ) -> std::task::Poll<Option<Self::Item>> {
        self.0.poll_recv(cx)
    }
}

fn build_synthetic_frame(
    frame_seq: u64,
    sim_time: f64,
    point_count: usize,
    tex_w: u32,
    tex_h: u32,
) -> FrameChunk {
    let mut xs = Vec::with_capacity(point_count);
    let mut ys = Vec::with_capacity(point_count);
    let phase = sim_time * 2.4;
    for i in 0..point_count {
        let u = (i as f64) / ((point_count - 1).max(1) as f64);
        let x = u * 10.0;
        let y = (x * 1.3 + phase).sin() * 0.7 + (x * 3.1 - phase * 1.5).cos() * 0.3;
        xs.push(x);
        ys.push(y);
    }

    let n_pix = (tex_w as usize) * (tex_h as usize);
    let mut tex_argb = Vec::with_capacity(n_pix * 4);
    for py in 0..tex_h {
        let fy = (py as f64) / (tex_h as f64);
        for px in 0..tex_w {
            let fx = (px as f64) / (tex_w as f64);
            let v = 0.5
                + 0.25 * (fx * 9.0 + phase).sin()
                + 0.25 * (fy * 9.0 - phase * 0.8).cos();
            let t = v.clamp(0.0, 1.0);
            let r = (30.0 + 200.0 * t) as u8;
            let g = (80.0 + 140.0 * (1.0 - (t - 0.5).abs() * 2.0).max(0.0)) as u8;
            let b = (220.0 - 150.0 * t) as u8;
            let pixel: u32 = (0xFFu32 << 24) | ((r as u32) << 16) | ((g as u32) << 8) | (b as u32);
            tex_argb.extend_from_slice(&pixel.to_le_bytes());
        }
    }

    FrameChunk {
        frame_seq,
        sim_time,
        xs,
        ys,
        tex_w,
        tex_h,
        tex_argb,
    }
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut listen_str = String::from("127.0.0.1:50061");
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        if arg == "--listen" {
            if let Some(v) = args.next() {
                listen_str = v;
            }
        } else if let Some(v) = arg.strip_prefix("--listen=") {
            listen_str = v.to_string();
        }
    }

    let addr: SocketAddr = listen_str.parse()?;
    eprintln!("grpc-sidecar listening on {addr}");
    Server::builder()
        .add_service(FrameStreamServer::new(SyntheticFrameService))
        .serve(addr)
        .await?;
    Ok(())
}
