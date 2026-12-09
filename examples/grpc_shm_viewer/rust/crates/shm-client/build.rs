fn main() -> Result<(), Box<dyn std::error::Error>> {
    println!("cargo:rerun-if-changed=../../proto/frame_stream.proto");
    tonic_build::compile_protos("../../proto/frame_stream.proto")?;
    Ok(())
}
