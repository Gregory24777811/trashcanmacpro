# TrashCan OS Android SDK & JDK environment exports

if [ -d /opt/android-sdk ]; then
    export ANDROID_HOME="/opt/android-sdk"
    export ANDROID_SDK_ROOT="/opt/android-sdk"

    if [ -z "${JAVA_HOME:-}" ] && command -v javac >/dev/null 2>&1; then
        _javac_bin="$(readlink -f "$(command -v javac)" 2>/dev/null || command -v javac)"
        export JAVA_HOME="$(dirname "$(dirname "${_javac_bin}")")"
        unset _javac_bin
    fi

    for _sdk_bin in "${ANDROID_HOME}/cmdline-tools/latest/bin" "${ANDROID_HOME}/platform-tools"; do
        if [ -d "${_sdk_bin}" ]; then
            case ":${PATH}:" in
                *":${_sdk_bin}:"*) ;;
                *) PATH="${PATH}:${_sdk_bin}" ;;
            esac
        fi
    done
    unset _sdk_bin

    _latest_bt="$(ls -1d "${ANDROID_HOME}/build-tools/"* 2>/dev/null | sort -V | tail -n 1 || true)"
    if [ -n "${_latest_bt}" ] && [ -d "${_latest_bt}" ]; then
        case ":${PATH}:" in
            *":${_latest_bt}:"*) ;;
            *) PATH="${PATH}:${_latest_bt}" ;;
        esac
    fi
    unset _latest_bt

    export PATH
fi
