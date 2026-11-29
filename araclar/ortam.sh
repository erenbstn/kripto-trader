# Geliştirme ortamı (Git Bash). Kullanım:  source araclar/ortam.sh
# Sistem ayarlarını değiştirmez; yalnızca bu kabuk oturumu için geçerlidir.
PUSULA_DEV_ROOT="${PUSULA_DEV_ROOT:-$HOME/dev}"
export JAVA_HOME="$PUSULA_DEV_ROOT/jdk-17.0.21+9"
export ANDROID_HOME="$PUSULA_DEV_ROOT/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export PATH="$PUSULA_DEV_ROOT/flutter/bin:$JAVA_HOME/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
export PUB_CACHE="$PUSULA_DEV_ROOT/pub-cache"
