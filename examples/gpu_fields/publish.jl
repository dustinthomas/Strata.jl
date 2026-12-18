using Strata

function frame(w,h)
    list = DrawList(16)
    draw!(list,Rect(0,0,w,h),Texture2D(w,h))
    draw!(list,Rect(0,0,w,h),Stroke(rgba(118,169,194),2f0))
    buf = GpuExportBuffer()
    n = Int(gpu_export_frame!(buf,list,empty_sdf_atlas(),Int32(w),Int32(h)))
    @assert n > 0 && gpu_validate_buffer(buf.bytes,n)
    return "new Uint8Array([" * join(view(buf.bytes,1:n),",") * "])"
end

# Embed only repository-owned sources and the two validated draw lists.
source(file) = read(joinpath(@__DIR__,file),String)
literal(file) = "`" * replace(source(file), "`"=>"\\`", "\$"=>"\\\$") * "`"
function publish(; page="index.html", host="host.mjs", file_name="fields.html", data="", scalar=false)
    path = joinpath(@__DIR__,"..","..","build",file_name)
    mkpath(dirname(path))
    open(path,"w") do io
        println(io,source(page),"<script type=module>")
        println(io,source("../web/element_viewer/host/gl_exec.mjs"))
        println(io,"const shaders = {")
        for (key,file) in (("vert","main.vert"),("frag","main.frag"),
                           ("kawaseVert","kawase.vert"),("kawaseFrag","kawase.frag"))
            println(io,key,":",literal("../../shaders/es300/"*file*".glsl"),",")
        end
        for (key,file) in (("quad","quad.vert"),("heat","heat.frag"),("orbit","orbit.frag"))
            println(io,key,":",literal(file),",")
        end
        if scalar
            println(io,"scalar:",literal("scalar.frag"),",")
            println(io,"}; const commands = {scalar:",frame(512,256),"}")
        else
            println(io,"}; const commands = {heat:",frame(512,512),",orbit:",frame(512,256),"}")
        end
        println(io,data)
        println(io,source(host),"</script>")
    end
end
abspath(PROGRAM_FILE) == (@__FILE__) && publish()
