#!/usr/bin/env python3
"""把 tokenplan 数据服务一键部署到 Linux 云服务器（Ubuntu/Debian，已装 node 18+）。

用法（全部参数走环境变量或命令行参数，脚本内不含任何真实凭据）：

  set ECS_HOST=1.2.3.4
  set ECS_USER=root
  set ECS_PASS=<ssh_password>          # 或用 --key ~/.ssh/id_rsa
  set AUTH_USER=tokenplan
  set AUTH_PASS=<service_password>      # 公网 Basic Auth 密码，自己生成强口令

  python deploy_ecs.py --host %ECS_HOST% --user %ECS_USER% --password %ECS_PASS% ^
      --auth-user %AUTH_USER% --auth-pass %AUTH_PASS% ^
      --bailian-dir %USERPROFILE%\\.bailian --install-bl

依赖：pip install paramiko

脚本做的事（幂等，可重复执行）：
  1. 创建系统用户 tokenplan 与目录 /opt/tokenplan-service
  2. 可选：上传并执行 install-bailian-cli.sh 安装 bailian-cli 到 /opt/bailian-cli
  3. 上传 server.mjs
  4. 可选：把本机 .bailian 目录打包上传到 /opt/tokenplan-service/.bailian（OAuth 会话，权限 700/600）
  5. 写 /etc/systemd/system/tokenplan.service 并 enable --now
  6. 若服务器装有 caddy：备份 Caddyfile，追加 :$PUBLIC_PORT 反代站点（仅放行 tokenplan 路径），validate 后 reload
  7. 本机输出验证命令
"""
import argparse
import io
import os
import stat
import sys
import tarfile
import time

import paramiko

SERVICE_DIR = "/opt/tokenplan-service"
BL_DIR = "/opt/bailian-cli"
BL_BIN = BL_DIR + "/node_modules/.bin/bl"
SERVICE_NAME = "tokenplan"


def log(msg):
    print("[*] " + msg, flush=True)


class Remote:
    def __init__(self, host, port, user, password=None, key=None):
        self.client = paramiko.SSHClient()
        self.client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
        kwargs = dict(hostname=host, port=port, username=user, timeout=20)
        if key:
            kwargs["key_filename"] = key
        else:
            kwargs["password"] = password
        self.client.connect(**kwargs)
        self.sftp = self.client.open_sftp()

    def run(self, cmd, check=True):
        stdin, stdout, stderr = self.client.exec_command(cmd, get_pty=False, timeout=600)
        out = stdout.read().decode("utf-8", "replace")
        err = stderr.read().decode("utf-8", "replace")
        rc = stdout.channel.recv_exit_status()
        if rc != 0 and check:
            raise RuntimeError("remote command failed (rc=%s): %s\n--- stdout ---\n%s\n--- stderr ---\n%s" % (rc, cmd, out, err))
        return rc, out, err

    def put_text(self, remote_path, text, mode=0o644):
        data = text.encode("utf-8")
        with self.sftp.open(remote_path, "wb") as f:
            f.write(data)
        self.sftp.chmod(remote_path, mode)

    def put_file(self, local_path, remote_path, mode=0o644):
        self.sftp.put(local_path, remote_path)
        self.sftp.chmod(remote_path, mode)


def make_bailian_tar(local_dir):
    """把本机 ~/.bailian 打包成 tar 字节流（内存）。"""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tf:
        tf.add(local_dir, arcname=".bailian")
    buf.seek(0)
    return buf.getvalue()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default=os.environ.get("ECS_HOST", ""))
    ap.add_argument("--port", type=int, default=int(os.environ.get("ECS_PORT", "22")))
    ap.add_argument("--user", default=os.environ.get("ECS_USER", "root"))
    ap.add_argument("--password", default=os.environ.get("ECS_PASS", ""))
    ap.add_argument("--key", default=os.environ.get("ECS_KEY", ""))
    ap.add_argument("--auth-user", default=os.environ.get("AUTH_USER", "tokenplan"))
    ap.add_argument("--auth-pass", default=os.environ.get("AUTH_PASS", ""))
    ap.add_argument("--internal-port", type=int, default=3101)
    ap.add_argument("--public-port", type=int, default=7444)
    ap.add_argument("--bailian-dir", default=os.environ.get("BAILIAN_DIR", ""), help="本机 .bailian 目录（登录态），不传则跳过迁移")
    ap.add_argument("--install-bl", action="store_true", help="在服务器上安装 bailian-cli 到 /opt/bailian-cli")
    ap.add_argument("--skip-caddy", action="store_true")
    args = ap.parse_args()

    if not args.host:
        ap.error("--host 必填（或设置环境变量 ECS_HOST）")
    if not args.auth_pass:
        ap.error("--auth-pass 必填（公网 Basic Auth 密码，请用强口令）")
    if not (args.password or args.key):
        ap.error("需要 --password 或 --key")

    here = os.path.dirname(os.path.abspath(__file__))
    server_mjs = os.path.join(here, "..", "server", "server.mjs")
    install_sh = os.path.join(here, "install-bailian-cli.sh")
    if not os.path.isfile(server_mjs):
        raise SystemExit("找不到 server/server.mjs（应在归档目录的 server/ 下）")

    log("connecting to %s@%s:%s" % (args.user, args.host, args.port))
    r = Remote(args.host, args.port, args.user, password=args.password or None, key=args.key or None)
    try:
        _, out, _ = r.run("id -u; command -v node || true; node -v 2>/dev/null || true; command -v caddy || true")
        log("remote probe:\n" + out.strip())
        if "node" not in out:
            raise SystemExit("服务器没有 node（v18+ 必需），请先安装 Node.js")

        # 1) 用户与目录
        log("creating user %s and %s" % (SERVICE_NAME, SERVICE_DIR))
        r.run("id %s >/dev/null 2>&1 || useradd -r -s /usr/sbin/nologin %s" % (SERVICE_NAME, SERVICE_NAME))
        r.run("mkdir -p %s && chown -R %s:%s %s" % (SERVICE_DIR, SERVICE_NAME, SERVICE_NAME, SERVICE_DIR))

        # 2) bailian-cli
        if args.install_bl:
            log("installing bailian-cli to %s" % BL_DIR)
            r.put_file(install_sh, "/tmp/install-bailian-cli.sh", 0o755)
            r.run("bash /tmp/install-bailian-cli.sh && rm -f /tmp/install-bailian-cli.sh")
            r.run("chmod -R a+rX %s" % BL_DIR)
        rc, out, err = r.run("test -x %s && echo OK || echo MISSING" % BL_BIN, check=False)
        if "OK" not in out:
            log("WARNING: 未找到 %s，请加 --install-bl 或在服务器上手动安装 bailian-cli" % BL_BIN)

        # 3) 上传 server.mjs
        log("uploading server.mjs")
        r.put_file(server_mjs, SERVICE_DIR + "/server.mjs", 0o644)
        r.run("chown %s:%s %s/server.mjs" % (SERVICE_NAME, SERVICE_NAME, SERVICE_DIR))

        # 4) 迁移 .bailian 登录态
        if args.bailian_dir:
            bdir = os.path.expanduser(args.bailian_dir)
            if not os.path.isdir(bdir):
                raise SystemExit("找不到 --bailian-dir: " + bdir)
            log("uploading .bailian from %s" % bdir)
            data = make_bailian_tar(bdir)
            with r.sftp.open("/tmp/bailian-upload.tgz", "wb") as f:
                f.write(data)
            r.run("rm -rf %s/.bailian && tar -xzf /tmp/bailian-upload.tgz -C %s && rm -f /tmp/bailian-upload.tgz && "
                  "chown -R %s:%s %s/.bailian && chmod 700 %s/.bailian && find %s/.bailian -type f -exec chmod 600 {} + && "
                  "ls -la %s/.bailian | head -10"
                  % (SERVICE_DIR, SERVICE_DIR, SERVICE_NAME, SERVICE_NAME, SERVICE_DIR, SERVICE_DIR, SERVICE_DIR, SERVICE_DIR))
        else:
            log("skip .bailian migration（如尚未迁移，请加 --bailian-dir）")

        # 5) systemd 单元
        log("writing systemd unit %s.service" % SERVICE_NAME)
        unit = """[Unit]
Description=Token Plan usage API service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User={user}
Group={user}
WorkingDirectory={dir}
Environment=HOME={dir}
Environment=HOST=127.0.0.1
Environment=PORT={port}
Environment=BL_BIN={bl}
Environment=BL_TIMEOUT_MS=15000
Environment=CACHE_TTL_MS=60000
Environment=AUTH_USER={au}
Environment=AUTH_PASS={ap}
ExecStart=/usr/bin/node {dir}/server.mjs
Restart=always
RestartSec=3

NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths={dir}

[Install]
WantedBy=multi-user.target
""".format(user=SERVICE_NAME, dir=SERVICE_DIR, port=args.internal_port, bl=BL_BIN,
           au=args.auth_user, ap=args.auth_pass)
        r.put_text("/etc/systemd/system/%s.service" % SERVICE_NAME, unit, 0o600)
        r.run("systemctl daemon-reload && systemctl enable %s >/dev/null 2>&1; systemctl restart %s && sleep 2 && systemctl is-active %s" % (SERVICE_NAME, SERVICE_NAME, SERVICE_NAME))

        # 6) Caddy
        if not args.skip_caddy:
            rc, out, _ = r.run("command -v caddy || true", check=False)
            if "caddy" in out:
                log("configuring caddy reverse proxy on :%d" % args.public_port)
                snippet = """:{port} {{
\tencode zstd gzip
\trequest_body {{
\t\tmax_size 1MB
\t}}
\t@tokenplan {{
\t\tpath /tokenplan /api/quota /health
\t}}
\thandle @tokenplan {{
\t\treverse_proxy 127.0.0.1:{internal}
\t}}
\thandle {{
\t\trespond 404
\t}}
\theader {{
\t\tX-Content-Type-Options nosniff
\t\tReferrer-Policy no-referrer
\t\t-Server
\t}}
}}
""".format(port=args.public_port, internal=args.internal_port)
                exists = r.run("grep -qE '^:%d[[:space:]]*\\\\{' /etc/caddy/Caddyfile && echo YES || echo NO" % args.public_port, check=False)[1]
                if "YES" in exists:
                    log("Caddyfile 已有 :%d 站点，跳过追加（如需更新请手动编辑）" % args.public_port)
                else:
                    r.run("cp -a /etc/caddy/Caddyfile /etc/caddy/Caddyfile.bak-before-tokenplan-$(date +%s)")
                    r.put_text("/tmp/caddy-tokenplan.snippet", snippet, 0o644)
                    r.run("printf '\\n' >> /etc/caddy/Caddyfile && cat /tmp/caddy-tokenplan.snippet >> /etc/caddy/Caddyfile && rm -f /tmp/caddy-tokenplan.snippet")
                r.run("caddy validate --config /etc/caddy/Caddyfile && systemctl reload caddy && echo CADDY_RELOADED", check=False)
            else:
                log("服务器没有 caddy，跳过反代配置（需自行暴露 127.0.0.1:%d，或加 --skip-caddy 消除此提示）" % args.internal_port)

        # 7) 本机验证提示
        log("done. 现在可以验证：")
        print("  curl -i http://%s:%d/tokenplan" % (args.host, args.public_port))
        print("  curl -s -u %s:<AUTH_PASS> http://%s:%d/tokenplan" % (args.auth_user, args.host, args.public_port))
        print("  # 手机应用「设置」：地址 http://%s:%d/tokenplan ，账号 %s ，密码 <AUTH_PASS>" % (args.host, args.public_port, args.auth_user))
    finally:
        try:
            r.sftp.close()
        except Exception:
            pass
        r.client.close()


if __name__ == "__main__":
    main()
