// ============================================================
//  eye眼 · 依赖仓库配置
//
//  ⚠️ 为什么这里不能用模板默认的 google() / mavenCentral()
//  本机命令行无法访问 dl.google.com 和 repo.maven.apache.org
//  （代理只对浏览器生效），必须换成国内镜像。
//
//  ⚠️ 为什么镜像必须写在这里，而不是全局 init.d 脚本里
//  Gradle 的规则是：项目里只要声明了仓库，就不再使用 settings 级仓库。
//  而 Flutter 的 Gradle 插件会把「Flutter 引擎构件」仓库加到项目级，
//  所以项目级仓库列表是实际生效的那一份 → 镜像必须写在这一层。
//  （全局 init.d 脚本里的镜像对插件解析仍然有效，保留不动。）
//
//  ⚠️⚠️ 2026-09-20 补的第二层：**buildscript 仓库**
//
//  Flutter 的「插件」（`shared_preferences_android` 这一类）**每个都自带
//  一份 buildscript 块**，里面写死了它自己要的 AGP / Kotlin 插件版本：
//
//      buildscript {
//          repositories { google(); mavenCentral() }
//          dependencies { classpath("com.android.tools.build:gradle:8.13.1") }
//      }
//
//  这份 repositories 是插件**自己**声明的，跟下面那份 allprojects 里的
//  毫无关系 —— 于是它照样直奔 dl.google.com，然后整个构建在配置阶段就挂了：
//
//      > Could not resolve com.android.tools.build:gradle:8.13.1.
//          > Could not GET 'https://dl.google.com/dl/android/maven2/...'
//
//  解药就是下面 `allprojects { buildscript { ... } }` 那一段：
//  root 项目在配置阶段先替所有子项目（含 Flutter 插件）往 **buildscript 的**
//  仓库列表里塞一份镜像，插件自己那份 google() 只能追加在后面，永远轮不到。
//
//  💡 关键区别：往 `buildscript.repositories` 加仓库**不会**踩到
//  「PREFER_SETTINGS」那个坑 —— 那个限制只管 dependencyResolutionManagement
//  和 project.repositories，跟 buildscript 的 classpath 解析是两码事。
//
//  ⚠️ 阿里云 google 镜像响应偏慢（实测单文件 11~15 秒），
//  Gradle 首次解析整条插件链要几分钟，属正常现象，别当成卡死。
// ============================================================
allprojects {

    // ① 插件自身的构建脚本 classpath（AGP、Kotlin Gradle Plugin……）
    //    这一层是 2026-09-20 补的，少了它 Android 构建根本走不到编译那一步
    buildscript.repositories.apply {
        maven { url = uri("https://maven.aliyun.com/repository/google") }
        maven { url = uri("https://maven.aliyun.com/repository/gradle-plugin") }
        maven { url = uri("https://maven.aliyun.com/repository/public") }
    }

    // ② 应用与插件的普通依赖
    repositories {
        // 阿里云镜像 · Google Maven（AGP、androidx、material 等）
        maven { url = uri("https://maven.aliyun.com/repository/google") }
        // 阿里云镜像 · Maven Central（绝大多数第三方库）
        maven { url = uri("https://maven.aliyun.com/repository/public") }
        // Flutter 引擎的 Android 构件（io.flutter:arm64_v8a_debug 等）
        // 正常由 Flutter 插件依据环境变量 FLUTTER_STORAGE_BASE_URL 自动添加，
        // 这里显式再写一份，避免环境变量未生效时构建失败。
        maven { url = uri("https://mirrors.cloud.tencent.com/flutter/download.flutter.io") }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
