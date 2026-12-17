import zipfile, os, sys, time

zip_path = r"D:\dev\platform-36_r02.zip"
dest = r"D:\dev\android-sdk\platforms"
target = os.path.join(dest, "android-36")

os.makedirs(dest, exist_ok=True)

t0 = time.time()
with zipfile.ZipFile(zip_path) as z:
    names = [n for n in z.namelist() if not n.endswith("/")]
    total = len(names)
    print("总文件数: %d" % total, flush=True)
    done = 0
    failed = []
    for info in z.infolist():
        if info.filename.endswith("/"):
            # 目录
            p = os.path.join(dest, info.filename.replace("/", os.sep))
            try:
                os.makedirs(p, exist_ok=True)
            except Exception as e:
                failed.append((info.filename, str(e)))
            continue
        p = os.path.join(dest, info.filename.replace("/", os.sep))
        try:
            os.makedirs(os.path.dirname(p), exist_ok=True)
            with z.open(info) as src, open(p, "wb") as dst:
                dst.write(src.read())
            done += 1
        except Exception as e:
            failed.append((info.filename, str(e)))
        if done % 1000 == 0 and done:
            print("  已解压 %d/%d  (%.0fs)" % (done, total, time.time() - t0), flush=True)
    print("完成: %d/%d, 失败 %d, 耗时 %.0fs" % (done, total, len(failed), time.time() - t0), flush=True)
    for f, e in failed[:20]:
        print("  FAIL: %s -> %s" % (f, e), flush=True)
