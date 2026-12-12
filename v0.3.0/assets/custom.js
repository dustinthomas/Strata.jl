document.addEventListener("DOMContentLoaded", function () {
    const videos = document.querySelectorAll("article video");
    for (const v of videos) {
        v.autoplay = true;
        v.loop = true;
        v.muted = true;
        v.playsInline = true;
        v.play().catch(() => {});
    }
});
