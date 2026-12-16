pragma Singleton
import QtQuick

QtObject {
    function env(name) {
        if (typeof backend !== "undefined" && backend) {
            return backend.qsEnv(String(name || ""));
        }
        return "";
    }

    function execDetached(argv) {
        if (typeof backend !== "undefined" && backend) {
            var arr = Array.isArray(argv) ? argv : [argv];
            backend.execDetached(arr);
        }
    }
}
