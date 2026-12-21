// Runs inside Safari when a page is shared to Library. When the page is a picture opened on its own,
// it hands over that picture as it is already shown (nothing is downloaded); for other pages it
// reports that there is no picture, and the picture can be shared by touching and holding it.
var LibraryPreprocessor = function() {};

LibraryPreprocessor.prototype = {
    run: function(args) {
        args.completionFunction(libraryPagePicture());
    },
    finalize: function(args) {}
};

// Safari's canvas holds at most about 16.7 million pixels; larger pictures are scaled to fit.
var libraryMaxPixels = 16000000;

function libraryPagePicture() {
    var type = (document.contentType || "").toLowerCase();
    if (type.indexOf("image/") !== 0) {
        return { error: "notPicture" };
    }
    var picture = document.images[0];
    if (!picture || !picture.complete || !picture.naturalWidth || !picture.naturalHeight) {
        return { error: "notLoaded" };
    }
    try {
        var width = picture.naturalWidth;
        var height = picture.naturalHeight;
        var scale = Math.min(1, Math.sqrt(libraryMaxPixels / (width * height)));
        var canvas = document.createElement("canvas");
        canvas.width = Math.max(1, Math.floor(width * scale));
        canvas.height = Math.max(1, Math.floor(height * scale));
        canvas.getContext("2d").drawImage(picture, 0, 0, canvas.width, canvas.height);
        var jpeg = type === "image/jpeg" || type === "image/jpg";
        var data = canvas.toDataURL(jpeg ? "image/jpeg" : "image/png", 0.95);
        if (data.indexOf("base64,") < 0) {
            return { error: "unreadable" };
        }
        return { picture: data };
    } catch (e) {
        return { error: "unreadable" };
    }
}

var ExtensionPreprocessingJS = new LibraryPreprocessor();
