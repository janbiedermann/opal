// Driver for Node 22 or greater and GraalNodeJs
if (Opal.platform.name == "node") {
  Opal.queue(function () {
    const platform = Opal.platform;

    // imports
    const child_process = require("node:child_process");
    const cluster = require("node:cluster");
    const crypto = require("node:crypto");
    const fs = require("node:fs");
    const os = require("node:os");
    const path = require("node:path");
    const process = Opal.global.process;
    const url = require("node:url");
    const zlib = require("node:zlib");

    // we need to pass the 'node_modules' path to spawning processes, so lets detect it:
    let node_modules_path;
    if (fs.existsSync(path.join(process.cwd(), "node_modules")))
      node_modules_path = path.resolve(path.join(process.cwd(), "node_modules"));

    // allow access to modules from stdlib, this is node specific and used by
    // open-uri and digest
    platform.modules = { child_process, crypto, fs, os, path, url, zlib };

    // Random numbers
    platform.crypto_get_random_values = (buffer) => crypto.randomFillSync(buffer);

    // Helpers

    // IO helper function to raise correct Ruby Error instead of platform specific error
    function action(action, ...args) {
      try {
        return action(...args);
      } catch (error) {
        let code = error.code;
        if (code === "ERR_SYSTEM_ERROR" && error.info?.code) code = error.info.code;
        // Errno is autoloaded, to make sure it gets loaded eventually, must use const_get here
        if (Opal.Object.$const_get("Errno").$constants().indexOf(code) >= 0) {
          let error_class = Opal.Errno.$const_get(code);
          Opal.Kernel.$raise(error_class.$new(error.message));
        }
        Opal.Kernel.$raise(error);
      }
    }

    // RUBY_PLATFORM and some OS dependent switches
    if (os.platform().startsWith("win")) {
      platform.ruby_platform = "opal mswin";
      platform.windows = true;
      platform.fs_casefold = true;
      platform.null_device = "NUL";
      platform.sysconfdir = Opal.nil;
      platform.alt_sep = "\\";
      platform.path_sep = ";";
    } else {
      if (os.platform().includes("linux")) platform.ruby_platform = "opal linux";
      else if (os.platform().includes("freebsd")) platform.ruby_platform = "opal freebsd";
      else if (os.platform().includes("darwin")) {
        platform.ruby_platform = "opal darwin";
        platform.macos = true;
      } else platform.ruby_platform = "opal";
      platform.fs_casefold = false;
      platform.null_device = "/dev/null";
      platform.sysconfdir = "/etc";
      platform.path_sep = ":";
    }
    platform.sep = path.sep;

    // Some platform info
    platform.available_parallelism = os.availableParallelism;
    platform.machine = os.machine;
    platform.nodename = os.hostname;
    platform.release = os.release;
    platform.sysname = os.type;
    platform.tmpdir = () => os.tmpdir().replaceAll(path.sep, "/");
    platform.version = os.version;

    // Exit
    platform.exit = process.exit;

    // Sleep
    platform.sleep = platform.sleep_atomics;

    // ARGV
    platform.argv = process.argv.slice(1);
    if (platform.argv[1] === "--") platform.argv.splice(1, 1);
    // The drill runners execute the program from a temporary runner file;
    // they pass the script name through the environment so $0 names the
    // script, not the runner.
    if (typeof process.env.OPAL_PROGRAM_NAME === "string") platform.argv[0] = process.env.OPAL_PROGRAM_NAME;

    // ENV
    platform.env_keys = () => Object.keys(process.env).sort();
    platform.env_get = (key) => process.env[key];
    platform.env_del = (key) => {
      delete process.env[key];
    };
    platform.env_has = (key) => process.env[key] != null;
    platform.env_set = (key, value) => {
      if (key === "TZ") {
        // Node understands only timezones in the form of "TZ identifiers" like in the Table at
        // https://en.wikipedia.org/wiki/List_of_tz_database_time_zones. To make setting TZ work
        // when given in Ruby style "PDT8:00:00", it must be converted to "Etc/GMT+8". TZ can be set to "PDT8:00:00",
        // but node will not change its timezone, "Etc/GMT+8" must be used in this case to have an effect on eg.
        // new Date(). This applies to other zones too, of course, but just for specs, lets be happy with a few.
        if (value.includes(":")) {
          let val = value.slice(0, 4);
          switch (val) {
            case "PDT8":
              value = "Etc/GMT+8";
              break;
            case "CST6":
              value = "Etc/GMT+6";
              break;
          }
        }
        // In case a invalid format is given, UTC is used. Valid formats:
        if (
          !(
            value.match(/^\w+\/\w+$/) || // America/Ensenada
            value.match(/^Etc\/GMT[-+]\d$/) || // Etc/GMT+7
            value.match(/^\w+$/) // Japan
          )
        ) {
          // POSIX-style zones like "AST-3", "EST5EDT" or "PDT8:00:00"
          // (the offset sign is inverted in TZ), as given by ruby/spec.
          const posix = value.match(/^([A-Za-z]{3,5})([+-]?)(\d{1,2})(:\d{1,2}(:\d{1,2})?)?([A-Za-z]{3,5})?$/);
          if (posix) {
            const hours = parseInt(posix[3], 10);
            value = (posix[2] === "-" ? `Etc/GMT-${hours}` : `Etc/GMT+${hours}`);
          }
          else value = "UTC";
        }
      }
      return (process.env[key] = value);
    };

    // Some constants
    platform.PRIO_PROCESS = 0;
    platform.PRIO_PGRP = 1;
    platform.PRIO_USER = 2;
    if (process.platform === "linux" || process.platform === "android") {
      // sys/resource.h; RLIM_INFINITY rounds to the even double 2**64, past
      // JS integers (Opal still answers Integer for it, and no spec checks
      // the exact value on Linux)
      platform.RLIM_INFINITY = 2 ** 64 - 1;
      platform.RLIM_SAVED_MAX = 2 ** 64 - 1;
      platform.RLIM_SAVED_CUR = 2 ** 64 - 1;
      platform.RLIMIT_CPU = 0;
      platform.RLIMIT_FSIZE = 1;
      platform.RLIMIT_DATA = 2;
      platform.RLIMIT_STACK = 3;
      platform.RLIMIT_CORE = 4;
      platform.RLIMIT_RSS = 5;
      platform.RLIMIT_NPROC = 6;
      platform.RLIMIT_NOFILE = 7;
      platform.RLIMIT_MEMLOCK = 8;
      platform.RLIMIT_AS = 9;
      platform.RLIMIT_LOCKS = 10;
      platform.RLIMIT_SIGPENDING = 11;
      platform.RLIMIT_MSGQUEUE = 12;
      platform.RLIMIT_NICE = 13;
      platform.RLIMIT_RTPRIO = 14;
      platform.RLIMIT_RTTIME = 15;
    }

    // Syscalls
    // Some of the functions are not available on all platforms node runs on.
    platform.chdir = (dir_name) => action(process.chdir, dir_name);
    platform.chmod = (file_name, mode) => action(fs.chmodSync, file_name, mode);
    platform.chown = (file_name, uid, gid) => action(fs.chownSync, file_name, uid, gid);
    if (fs.fchmodSync) {
      platform.fchmod = (fd, mode) => action(fs.fchmodSync, fd, mode);
    }
    if (fs.fchownSync) {
      platform.fchown = (fd, uid, gid) => action(fs.fchownSync, fd, uid, gid);
    }
    platform.ftruncate = (fd, len) => action(fs.ftruncateSync, fd, len);
    platform.getegid = typeof process.getegid === "function" ? process.getegid : () => -1;
    platform.geteuid = typeof process.geteuid === "function" ? process.geteuid : () => -1;
    platform.getgid = typeof process.getgid === "function" ? process.getgid : () => -1;
    platform.getgroups = typeof process.getgroups === "function" ? process.getgroups : () => [];
    platform.getpid = () => process.pid;
    platform.getppid = () => process.ppid;
    // process.c's posix_sh_cmds table: a single-string command reaches
    // /bin/sh unless it holds a shell metacharacter AND its first word is
    // none of these POSIX builtins/reserved words. Only the direct-exec form
    // gets CRuby's executability check, so a builtin word (spawn("exit 0"))
    // answers "no problem" here - the shell runs it.
    const POSIX_SH_CMDS = new Set(["!", ".", ":", "break", "case", "continue",
      "do", "done", "elif", "else", "esac", "eval", "exec", "exit", "export",
      "fi", "for", "if", "in", "readonly", "return", "set", "shift", "then",
      "times", "trap", "unset", "until", "while"]);
    // CRuby checks the command's executability before the spawn returns
    // (when the command line reaches exec directly, not through shell
    // metacharacters): a missing file answers ENOENT, an unexecutable one
    // EACCES, both naming the bare subject. Answers null when the command
    // can exec, [code, subject] when it cannot.
    platform.precheck_exec = (cmd, pathOverride) => {
      if (POSIX_SH_CMDS.has(cmd)) return null;
      const check = (p) => {
        let st;
        try {
          st = fs.statSync(p);
        } catch (e) {
          return e.code === "ENOENT" ? ["ENOENT", cmd] : ["EACCES", cmd];
        }
        if (st.isDirectory()) return ["EACCES", cmd]; // the shell's EACCES too
        try {
          fs.accessSync(p, fs.constants.X_OK);
        } catch {
          return ["EACCES", cmd];
        }
        return null;
      };
      if (cmd.includes("/")) return check(cmd);
      const search = (pathOverride != null ? pathOverride : process.env.PATH) || "";
      let enoent = false;
      for (const dir of search.split(path.delimiter)) {
        if (!dir) continue;
        const r = check(path.join(dir, cmd));
        if (r === null) return null;
        if (r[0] === "ENOENT") enoent = true;
      }
      return enoent ? ["ENOENT", cmd] : ["EACCES", cmd];
    };
    // CRuby's spawn child fails chdir before exec: a missing directory
    // answers ENOENT, a non-directory ENOTDIR, both naming the bare path.
    platform.precheck_chdir = (dir) => {
      let st;
      try {
        st = fs.statSync(dir);
      } catch (e) {
        return [e.code === "ENOTDIR" ? "ENOTDIR" : "ENOENT", dir];
      }
      return st.isDirectory() ? null : ["ENOTDIR", dir];
    };
    // Process.getpgid: node has no getpgid(2); /proc/<pid>/stat answers the
    // same field POSIX does. "0" means this process, and a dead pid answers
    // ESRCH like the syscall. The comm field can hold spaces and parens, so
    // the numeric tail is read after the last ")".
    platform.getpgid = (pid) => {
      const target = pid === 0 ? process.pid : pid;
      let stat;
      try {
        stat = fs.readFileSync("/proc/" + target + "/stat", "utf8");
      } catch (e) {
        if (e.code === "ENOENT") Opal.Kernel.$raise(Opal.Errno.ESRCH.$new());
        return null;
      }
      const rest = stat.slice(stat.lastIndexOf(")") + 2).split(" ");
      const pgid = parseInt(rest[2], 10);
      return Number.isNaN(pgid) ? null : pgid;
    };
    // Process.getrlimit: /proc/self/limits carries the same table the
    // syscall reads; "unlimited" answers null and the corelib substitutes
    // RLIM_INFINITY.
    platform.getrlimit = (resource) => {
      const RLIMIT_NAMES = [
        "cpu time",
        "file size",
        "data size",
        "stack size",
        "core file size",
        "resident set",
        "processes",
        "open files",
        "locked memory",
        "address space",
        "file locks",
        "pending signals",
        "msgqueue size",
        "nice priority",
        "realtime priority",
        "realtime timeout",
      ];
      const name = RLIMIT_NAMES[resource];
      if (name === undefined) return null;
      let table;
      try {
        table = fs.readFileSync("/proc/self/limits", "utf8");
      } catch {
        return null;
      }
      // the label holds single spaces and the columns are padded: the two
      // value fields are the first numeric/"unlimited" word run, the units
      // word follows them (and "Max nice priority" has no units word)
      const isValue = (w) => w === "unlimited" || /^\d+$/.test(w);
      for (const line of table.split("\n")) {
        const fields = line.trim().split(/\s+/);
        if (fields[0] !== "Max" || fields.length < 4) continue;
        let i = 1;
        while (i < fields.length && !isValue(fields[i])) i++;
        if (fields.length - i < 2) continue;
        const label = fields.slice(1, i).join(" ");
        if (label === name) {
          // "unlimited" answers null here: 2**64-1 does not survive JS
          // numbers, and the corelib substitutes RLIM_INFINITY as a Ruby
          // Integer
          const val = (s) => (s === "unlimited" ? null : parseInt(s, 10));
          return { cur: val(fields[i]), max: val(fields[i + 1]) };
        }
      }
      return null;
    };
    // Process.setrlimit: prlimit(1) with no command is the syscall; it
    // runs synchronously, so the transient change is invisible.
    platform.setrlimit = (resource, cur, max) => {
      const RLIMIT_OPTS = [
        "--cpu",
        "--fsize",
        "--data",
        "--stack",
        "--core",
        "--rss",
        "--nproc",
        "--nofile",
        "--memlock",
        "--as",
        "--locks",
        "--sigpending",
        "--msgqueue",
        "--nice",
        "--rtprio",
        "--rttime",
      ];
      const opt = RLIMIT_OPTS[resource];
      if (opt === undefined) return false;
      const fmt = (v) => (v >= 2 ** 64 - 1 || v < 0 ? "unlimited" : String(v));
      try {
        child_process.execFileSync(
          "/usr/bin/prlimit",
          [opt + "=" + fmt(cur) + ":" + fmt(max), "--pid=" + process.pid],
          { stdio: "ignore" },
        );
      } catch (e) {
        Opal.Kernel.$raise(Opal.SystemCallError, "prlimit failed: " + (e.message || e));
      }
      return true; // success: the corelib answers nil
    };
    // Process.sysconf: the handful of names reachable without a libc call.
    platform.SC_NGROUPS_MAX = "NGROUPS_MAX";
    platform.SC_PAGE_SIZE = "PAGE_SIZE";
    platform.SC_NPROCESSORS_ONLN = "NPROCESSORS_ONLN";
    platform.SC_CLK_TCK = "CLK_TCK";
    platform.sysconf = (name) => {
      switch (name) {
        case "NGROUPS_MAX":
          try {
            return parseInt(fs.readFileSync("/proc/sys/kernel/ngroups_max", "utf8"), 10);
          } catch {
            return 65536;
          }
        case "PAGE_SIZE":
          return (os.pageSizes && os.pageSizes[0]) || 4096;
        case "NPROCESSORS_ONLN":
          return os.cpus().length;
        case "CLK_TCK":
          return 100;
        default:
          return null;
      }
    };
    // CLOCK_PROCESS_CPUTIME_ID / CLOCK_THREAD_CPUTIME_ID: process.cpuUsage
    // counts from process boot, as CRuby's getrusage(2)-based clocks do;
    // microseconds -> the millisecond unit the clock table uses. Opal runs
    // one thread, so the thread clock is the process clock.
    platform.clock_cputime = () => {
      const u = process.cpuUsage();
      return (u.user + u.system) / 1000;
    };
    platform.getpriority = (kind, pid) => os.getPriority(pid === 0 || pid === process.pid ? process.pid : pid);
    platform.getuid = typeof process.getuid === "function" ? process.getuid : () => -1;
    platform.initgroups =
      typeof process.initgroups === "function" ? (user, gid) => action(process.initgroups, user, gid) : () => [];
    platform.kill = (pid, signal) => {
      // signal is a bare signal name ("TERM"), or "0" for the liveness
      // probe; answers "ESRCH" when the process is gone so the corelib can
      // raise the Ruby errno itself (a thrown node error would only reach a
      // bare rescue and vanish). The Signal.list map is keyed by those bare
      // names, so look the name up as it stands (an "SIG"+name key never hit
      // it and node silently fell back to its SIGTERM default).
      if (signal !== "0" && children[pid]) {
        children[pid].kill(platform.process_sig_list.get(signal));
        delete children[pid];
        return null;
      }
      const sig = signal === "0" ? 0 : platform.process_sig_list.get(signal);
      try {
        process.kill(pid, sig);
      } catch (e) {
        return e.code === "ESRCH" ? "ESRCH" : null;
      }
      return null;
    };
    platform.link = (path_name, new_path_name) => action(fs.linkSync, path_name, new_path_name);
    platform.lstat = (file_name) => action(fs.lstatSync, file_name);
    platform.mkdir = (dir_name, mode) => {
      action(fs.mkdirSync, dir_name, { mode: mode });
      // Sometimes on Windows mode is not set correctly in mkdirSync
      if (platform.windows) fs.chmodSync(dir_name, mode);
    };
    platform.readlink = (path_name) => action(fs.readlinkSync, path_name).replaceAll(path.sep, "/");
    platform.rename = (old_name, new_name) => action(fs.renameSync, old_name, new_name);
    platform.rmdir = (dir_name) => {
      if (fs.existsSync(dir_name)) {
        // On Windows rmdirSync may throw the wrong exception, ENOENT instead of ENOTDIR
        let stat = fs.lstatSync(dir_name);
        if (!stat.isDirectory()) {
          let error_class = Opal.Object.$const_get("Errno").$const_get("ENOTDIR");
          Opal.Kernel.$raise(error_class.$new("not a directory"));
        }
      }
      action(fs.rmdirSync, dir_name);
    };
    platform.setegid = typeof process.setegid === "function" ? (gid) => action(process.setegid, gid) : () => -1;
    platform.seteuid = typeof process.seteuid === "function" ? (uid) => action(process.seteuid, uid) : () => -1;
    platform.setgid = typeof process.setgid === "function" ? (gid) => action(process.setgid, gid) : () => -1;
    platform.setgroups = (grps) => {
      if (typeof process.setgroups === "function") return action(process.setgroups, grps);
      return [];
    };
    platform.setpriority = (_kind, pid, prio) =>
      action((p) => (os.setPriority(pid === 0 ? process.pid : pid, p), 0), prio);
    platform.setproctitle = (title) => {
      process.title = title;
    };
    platform.setuid = typeof process.setuid === "function" ? (uid) => action(process.setuid, uid) : () => -1;
    platform.stat = (file_name) => action(fs.statSync, file_name);
    platform.symlink = (path_name, new_path_name) => action(fs.symlinkSync, path_name, new_path_name);
    platform.truncate = (file_name, len) => action(fs.truncateSync, file_name, len);
    platform.unlink = (file_name) => action(fs.unlinkSync, file_name);
    platform.umask = process.umask;

    // Process
    const children = { __proto__: null };
    const traps = { __proto__: null };

    platform.process_sig_list = new Map()
      .set("EXIT", 0)
      .set("HUP", 1)
      .set("INT", 2)
      .set("ILL", 4)
      .set("TRAP", 5)
      .set("ABRT", 6)
      .set("IOT", 6)
      .set("FPE", 8)
      .set("KILL", 9)
      .set("BUS", 7)
      .set("SEGV", 11)
      .set("SYS", 31)
      .set("PIPE", 13)
      .set("ALRM", 14)
      .set("TERM", 15)
      .set("URG", 23)
      .set("STOP", 19)
      .set("TSTP", 20)
      .set("CONT", 18)
      .set("CHLD", 17)
      .set("CLD", 17)
      .set("TTIN", 21)
      .set("TTOU", 22)
      .set("IO", 29)
      .set("XCPU", 24)
      .set("XFSZ", 25)
      .set("VTALRM", 26)
      .set("PROF", 27)
      .set("WINCH", 28)
      .set("USR1", 10)
      .set("USR2", 12)
      .set("PWR", 30)
      .set("POLL", 29);
    platform.process_is_primary = () => cluster.isPrimary;
    platform.process_is_worker = () => cluster.isWorker;
    platform.process_fork = () => cluster.fork();
    platform.process_worker_pid = (worker) => worker.process.pid;

    //
    // HTTP server
    //
    // The transport seam of the stdlib server (stdlib/net/http/server.rb):
    // the driver owns node's http/https/http2 modules, the request body
    // buffering and the cluster IPC; the Ruby layer owns the request
    // objects, the routing and the WebSocket protocol (against the
    // vendored ws library, not here). A platform without these functions
    // answers Net::HTTP::Server.supported? false.
    //
    // Raw handles: node's Server (opaque) and, per request, the raw
    // (Server)Request/ServerResponse/socket objects the Ruby layer passes
    // back to the primitives below.

    // Opal strings can be boxed String objects (corelib's $str), which
    // native APIs (node fs, cluster IPC, socket writes...) reject or
    // mangle; normalize to a JavaScript primitive string.
    function opal_js_string(v) {
      if (typeof v === "string") { return v; }
      if (v && v.$$is_string) { return v.toString(); }
      return String(v);
    }
    function js_string_or_null(v) {
      if (v == null || v === Opal.nil) { return null; }
      return opal_js_string(v);
    }

    platform.http_server_create = (options) => {
      const scheme = js_string_or_null(options.scheme) || "http";
      if (scheme === "https" || scheme === "http2") {
        // the Ruby layer validates the tls files before calling
        const opts = {
          key: fs.readFileSync(js_string_or_null(options.key_file)),
          cert: fs.readFileSync(js_string_or_null(options.cert_file)),
        };
        const ca = js_string_or_null(options.ca_file);
        if (ca) { opts.ca = fs.readFileSync(ca); }
        if (scheme === "http2") {
          opts.allowHTTP1 = true;
          const server = require("node:http2").createSecureServer(opts);
          server.opal_http2 = true;
          return server;
        }
        return require("node:https").createServer(opts);
      }
      return require("node:http").createServer();
    };

    // cb(raw_req, raw_res, body): body is a Ruby String or Opal.nil.
    // Bodies are buffered whole, as the Ruby Request wraps one StringIO.
    platform.http_server_on_request = (handle, callback) => {
      const deliver = (req, res) => {
        if (req.headers["content-length"] || req.headers["transfer-encoding"]) {
          let buffer = Buffer.from("");
          req.on("data", (d) => { buffer = Buffer.concat([buffer, Buffer.from(d)]); });
          req.on("end", () => callback.$call(req, res, buffer.toString()));
          req.on("aborted", () => {});
        } else {
          callback.$call(req, res, Opal.nil);
        }
      };
      if (handle.opal_http2) {
        const http2 = require("node:http2");
        handle.on("stream", (stream, headers) => {
          deliver(new http2.Http2ServerRequest(stream, headers), new http2.Http2ServerResponse(stream));
        });
      } else {
        handle.on("request", deliver);
      }
    };

    // cb(raw_req, socket, head): the Ruby layer completes the WebSocket
    // handshake with the vendored ws library.
    platform.http_server_on_upgrade = (handle, callback) => {
      handle.on("upgrade", (req, socket, head) => callback.$call(req, socket, head));
    };

    platform.http_server_listen = (handle, host, port, callback) => {
      handle.listen(port, opal_js_string(host), () => {
        if (callback !== undefined && callback !== null && callback !== Opal.nil) { callback.$call(); }
      });
    };

    // the port actually listening (0 in, an ephemeral port out), or nil
    platform.http_server_port = (handle) => {
      const address = handle.address();
      return address ? address.port : Opal.nil;
    };

    platform.http_server_close = (handle) => {
      handle.close();
    };

    // request primitives: the name/value pairs, names lower cased (node
    // lowercases header names), duplicated headers joined with ", ".
    platform.http_req_method = (raw) => String(raw.method);
    platform.http_req_path = (raw) => {
      const u = raw.url, qi = u.indexOf("?");
      return qi > 0 ? u.slice(0, qi) : u;
    };
    platform.http_req_query = (raw) => {
      const u = raw.url, qi = u.indexOf("?");
      return qi > 0 ? u.slice(qi + 1) : "";
    };
    platform.http_req_headers = (raw) => {
      const pairs = [], h = raw.headers;
      for (const k in h) {
        let v = h[k];
        if (Array.isArray(v)) { v = v.join(", "); }
        if (v !== undefined && v !== null) { pairs.push([k, String(v)]); }
      }
      return pairs;
    };

    // response primitives: headers arrive as a JS array of [name, value]
    // pairs; the raw of a rejected upgrade request is a plain socket,
    // which gets the status line written by hand.
    platform.http_res_write_status = (raw, status, headers) => {
      if (typeof raw.setHeader === "function") {
        raw.statusCode = status;
        for (const h of headers) {
          let v = h[1];
          if (v.$$is_array) { v = v.join("\n"); }
          raw.setHeader(h[0], v);
        }
      } else {
        let out = "HTTP/1.1 " + status + "\r\nConnection: close\r\n";
        for (const h of headers) {
          let v = h[1];
          if (v.$$is_array) { v = v.join("\n"); }
          out += h[0] + ": " + opal_js_string(v) + "\r\n";
        }
        out += "\r\n";
        raw.write(out);
      }
    };

    platform.http_res_write_chunk = (raw, chunk) => {
      // IO::Buffer carries its bytes as a DataView over an ArrayBuffer:
      // hand them over untouched, since a UTF-16 string round trip would
      // turn every character >= 0x80 into two bytes.
      if (chunk && chunk.data_view) {
        const dv = chunk.data_view;
        raw.write(Buffer.from(dv.buffer, dv.byteOffset, dv.byteLength));
        return;
      }
      // A body part may already be bytes: a Buffer/TypedArray (the gzip
      // bytes of the Opal::Assets middleware, say) goes over untouched -
      // a string round trip would corrupt it.
      if (Buffer.isBuffer(chunk) || chunk instanceof Uint8Array) {
        raw.write(chunk);
        return;
      }
      raw.write(opal_js_string(chunk));
    };

    platform.http_res_end = (raw) => {
      raw.end();
    };

    // rack.hijack: take the connection out of the HTTP parser's hands so
    // the Ruby layer can speak any protocol on it. Answers {socket, fd}
    // for an HTTP/1 connection, nil when there is no raw connection to
    // hand over: an HTTP/2 response is a stream sharing a connection
    // (hijacking it would break every other stream on it), and a socket
    // that is already gone is nothing to hijack.
    //
    // The second argument says whether the response's status and headers
    // should go out first - the partial (response header) form of
    // hijacking, where the server speaks the HTTP half; a full hijack
    // writes no HTTP at all, so it must not flush implicit headers.
    //
    // detachSocket is node's own detach (it clears the response's claim on
    // the socket); the parser consumes the connection through the
    // socket's "data" listener, so dropping that listener stops the
    // parsing - the bytes and the writing are the application's from here
    // on. The server's keep-alive timeout must not close the connection
    // under the application either.
    platform.http_res_hijack = (raw, flush_headers) => {
      if (raw.stream) return Opal.nil; // an Http2ServerResponse
      const socket = raw.socket;
      if (!socket || socket.destroyed) return Opal.nil;
      if (flush_headers && typeof raw.flushHeaders === "function") raw.flushHeaders();
      // detachSocket asserts the socket still belongs to this response,
      // so only call it while that is true
      if (socket._httpMessage === raw && typeof raw.detachSocket === "function") raw.detachSocket(raw.socket);
      socket.removeAllListeners("data");
      socket.removeAllListeners("end");
      socket.removeAllListeners("aborted");
      socket.setTimeout(0);
      if (socket.setNoDelay) socket.setNoDelay();
      return { socket: socket, fd: socket._handle ? socket._handle.fd : Opal.nil };
    };

    // cluster IPC: the pubsub channel of the Ruby server layer travels as
    // {c, m} payloads of primitive strings.
    platform.ipc_send = (channel, message) => {
      process.send({ c: opal_js_string(channel), m: opal_js_string(message) });
    };
    platform.ipc_on_worker_message = (callback) => {
      process.on("message", (message) => {
        if (message && message.c !== undefined && message.m !== undefined) {
          callback.$call(message.c, message.m);
        }
      });
    };
    // cb(worker_handle, channel, message) - the controller relay
    platform.ipc_on_cluster_message = (callback) => {
      cluster.on("message", (worker, message) => {
        if (message && message.c !== undefined && message.m !== undefined) {
          callback.$call(worker, message.c, message.m);
        }
      });
    };
    platform.ipc_worker_send = (worker, channel, message) => {
      worker.send({ c: opal_js_string(channel), m: opal_js_string(message) });
    };
    platform.ipc_worker_kill = (worker) => {
      worker.kill();
    };

    // node joins [cmd, ...args] into the `sh -c` string WITHOUT quoting the
    // arguments, so `-e puts Dir.pwd` loses its argument; build the shell
    // line (single-quoted, the sh safe set) and hand sh one string instead.
    // Opal corelib Arrays are real JS arrays ($$is_array marks them too),
    // so only a non-array second argument (the [cmd, argv0] rename form)
    // keeps node's raw join.
    // CRuby's process_args_cmd: a single-string command line runs WITHOUT
    // the shell when it carries none of these metacharacters (and its first
    // token is not a shell reserved word). Same list as process.c's strchr
    // test: *?{}[]<>()~&|\$;'`"# and newline, plus '=' before the first
    // blank (an assignment preceding the command name).
    function spawn_shell_needed(cmd) {
      const prog = String(cmd);
      const sh_cmds = [
        "if", "then", "else", "elif", "fi", "case", "esac", "for", "in",
        "do", "done", "while", "until", "function", "time", "select",
      ];
      let first = -1,
        firstLen = 0;
      for (let i = 0; i < prog.length; i++) {
        const ch = prog[i];
        if (ch === " " || ch === "\t") {
          if (first >= 0 && !firstLen) firstLen = i - first;
        } else if (first < 0) {
          first = i;
        }
        if ("*?{}[]<>()~&|\\$;'`\"\n#".includes(ch)) return true;
        if (ch === "=" && !firstLen) return true;
      }
      if (first >= 0) {
        if (!firstLen) firstLen = prog.length - first;
        const word = prog.slice(first, first + firstLen);
        if (sh_cmds.includes(word)) return true;
        // the same builtin exemption as precheck_exec: a builtin word has
        // no file to exec, so the direct (shell-less) spawnSync path would
        // only answer ENOENT for it - and CRuby lets it reach the shell.
        if (POSIX_SH_CMDS.has(word)) return true;
      }
      return false;
    }

    function shell_join_call(cmd, args) {
      if (!args) return [cmd, args];
      if (Array.isArray(args)) {
        let line = String(cmd);
        if (args.length === 0) return [cmd, args];
        for (let a of args) {
          a = String(a);
          line += " " + (/^[A-Za-z0-9_@%+=:,./-]+$/.test(a) ? a : "'" + a.replace(/'/g, `'\\''`) + "'");
        }
        return [line, null];
      }
      return [String(cmd) + " " + String(args), null];
    }

    // Process.spawn / Process.wait children.
    //
    // The main thread is synchronous (the Opal queue never pumps while Ruby
    // code runs), so libuv cannot report an async child and node exposes no
    // waitpid. Each async spawn therefore runs under a small sentinel shell
    // (the old bin/opal wrapper's trick): it records the child's exit status
    // into a status file through its EXIT trap, which fires both after a
    // normal wait and when the sentinel is signaled. Process.spawn polls
    // that file (CRuby's fork+errno pipe gives the same answer: a command
    // the shell cannot exec raises, with $? holding the shell's exit 126 or
    // 127), and Process.wait blocks on the file, through Atomics-free file
    // polling only. The command's stdin is the requested stdio fd (not a
    // tty), so the status file is written before the sentinel reports.
    const SPAWN_TMP = os.tmpdir();
    const SPAWN_PROBE_MS = 300;
    const spawn_managed = { __proto__: null }; // sentinel-or-command pid -> paths
    const popen_pids = { __proto__: null }; // IO.popen children (no sentinel)
    let err_seq = 0;
    // /proc process state: null when gone, "Z" for a zombie, else running
    function proc_state(pid) {
      try {
        const s = fs.readFileSync("/proc/" + pid + "/stat", "utf8");
        const at = s.lastIndexOf(") ");
        return at > 0 && s.length > at + 2 ? s[at + 2] : "?";
      } catch {
        return null;
      }
    }
    function spawn_files(pid) {
      const base = path.join(SPAWN_TMP, `opal-spawn-${process.pid}-${pid}`);
      return { script: base + ".sh", status: base + ".st", link: base + ".lk", pidfile: base + ".pid" };
    }
    function spawn_cleanup(f) {
      for (const p of [f.status, f.link, f.pidfile, f.script, f.errfile]) {
        if (!p) continue;
        try {
          fs.unlinkSync(p);
        } catch {
          /* gone */
        }
      }
    }
    // single-quoted for POSIX sh
    function sh_quote(s) {
      return "'" + String(s).replace(/'/g, "'\\''") + "'";
    }
    function spawn_poll_ms(ms) {
      const deadline = Date.now() + ms;
      while (Date.now() < deadline) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 1);
    }
    function spawn_read_status(file) {
      try {
        const t = fs.readFileSync(file, "utf8").trim();
        return t === "" ? null : parseInt(t, 10);
      } catch {
        return null;
      }
    }
    function spawn_child_dead(f) {
      try {
        const pid = parseInt(fs.readFileSync(f.pidfile, "utf8").trim(), 10);
        if (!pid) return false;
        process.kill(pid, 0);
        return false;
      } catch (e) {
        return e.code === "ESRCH";
      }
    }
    // A sentinel answers its status file from its EXIT trap, which runs after
    // the command's death - so a dead command (the pidfile pid) with no status
    // file yet says nothing: only the sentinel being gone (or a zombie, whose
    // traps already ran) without a status file means it never wrote one.
    function spawn_sentinel_gone(f) {
      if (!f.sentinel) return spawn_child_dead(f);
      const stt = proc_state(f.sentinel);
      return stt === null || stt === "Z";
    }
    // sh's own exec failures, reported on the captured stderr. bash writes
    // "sh: line N: SUBJECT: MESSAGE", dash writes "sh: SUBJECT: MESSAGE".
    // token is the command word from the spawn line: a word with no slash
    // was found through a PATH search, and CRuby reports those failures as
    // ENOENT (the file is not executable *through PATH*), not EACCES.
    function spawn_claim_status(f) {
      // exactly one waiter reaps the sentinel's status (link() is atomic)
      try {
        fs.linkSync(f.status, f.link);
      } catch (e) {
        if (e.code === "ENOENT") return null; // not exited yet
        return spawn_read_status(f.status); // another waiter claimed it
      }
      return spawn_read_status(f.link);
    }
    // never wait forever for a child that outlives the session
    process.on("exit", () => {
      for (const k of Object.keys(spawn_managed)) spawn_cleanup(spawn_managed[k]);
    });
    function spawn_waitpid(pid, flags) {
      const nohang = (flags & 1) === 1;
      // pid 0 means "any child in the calling process group": every
      // sentinel but a pgroup: true/0 one shares the group of its parent.
      const keys = pid === -1 ? Object.keys(spawn_managed)
        : pid === 0 ? Object.keys(spawn_managed).filter((k) => !spawn_managed[k] || !spawn_managed[k].detached_group)
        : spawn_managed[pid] ? [String(pid)] : [];
      if (keys.length === 0) {
        if (pid > 0 && popen_pids[pid]) {
          // an IO.popen child: no sentinel status file for it, its exit
          // status belongs to IO#close; wait only sees liveness
          if (proc_state(pid) === null) return { pid: -1, errno: 10 };
          if (nohang) return { pid: null, status: null, exited: false, code: 0, signal: null };
          const until = Date.now() + 10 * 60000;
          for (;;) {
            const stt = proc_state(pid);
            if (stt === null || stt === "Z") break;
            if (Date.now() > until) return { pid: -1, errno: 10 };
            spawn_poll_ms(3);
          }
          delete popen_pids[pid];
          return { pid, status: null, exited: false, code: 0, signal: null };
        }
        return { pid: -1, errno: 10 };
      }
      const deadline = Date.now() + 10 * 60000;
      for (;;) {
        for (const k of keys) {
          const f = spawn_managed[k];
          if (!f) continue;
          const st = spawn_claim_status(f);
          if (st !== null || (spawn_sentinel_gone(f) && !fs.existsSync(f.status))) {
            delete spawn_managed[k];
            spawn_cleanup(f);
            // a sentinel reports a signaled child as 128 + signum (its own
            // TERM trap answers 143); CRuby models that as WIFSIGNALED
            const signal = st !== null && st > 128 && st <= 128 + 64 ? st - 128 : null;
            const spid = parseInt(k, 10);
            return { pid: spid, status: signal === null ? st : null, exited: signal === null && st !== null, signal, code: 0 };
          }
        }
        if (nohang) return { pid: null, status: null, exited: false, code: 0, signal: null };
        if (Date.now() > deadline) return { pid: -1, errno: 10 };
        spawn_poll_ms(3);
      }
    }
    // Child output decoded without losing bytes: strict UTF-8 when the
    // bytes all read that way, else one character per byte (the shape
    // io/buffer.rb's decode_buffer hands to IO), the raw flag telling the
    // Ruby layer to keep those characters rather than re-encode them.
    function decode_child_output(buf) {
      if (!buf) return { text: null, raw: false };
      try {
        return { text: new TextDecoder("utf-8", { fatal: true }).decode(buf), raw: false };
      } catch {
        return { text: buf.toString("latin1"), raw: true };
      }
    }

    platform.process_spawn = function () {
      let res,
        opts = arguments[arguments.length - 1],
        wait = opts.wait;
      delete opts.wait;
      // node walks the stdio array positionally and skips the holes of a
      // sparse one, so an fd mapped to index 18 by an Integer option key
      // never reaches the child unless the gaps are real entries. 'ignore'
      // keeps the gap from inheriting the parent's own descriptor there
      // (CRuby's CLOEXEC default closes those; node's inherit clears it).
      if (opts.stdio && typeof opts.stdio === "object" && opts.stdio.length) {
        const s = opts.stdio;
        for (let i = 0; i < s.length; i++) if (!(i in s)) s[i] = "ignore";
      }
      if (!opts.env) opts.env = process.env;
      if (node_modules_path) {
        if (!opts.env.NODE_PATH) opts.env.NODE_PATH = "";
        if (opts.env.NODE_PATH.length > 0) opts.env.NODE_PATH += platform.windows ? ";" : ":";
        opts.env.NODE_PATH += node_modules_path;
      }
      if (platform.windows) opts.windowsHide = true;
      else opts.shell = "sh";
      if (wait) {
        if (platform.windows) {
          let [c, a] = shell_join_call(arguments[0], arguments[1]);
          arguments[0] = c;
          arguments[1] = a;
        } else if (spawn_shell_needed(arguments[0])) {
          let [c, a] = shell_join_call(arguments[0], arguments[1]);
          arguments[0] = c;
          arguments[1] = a;
        } else {
          // CRuby's process_args_cmd bypasses the shell for a command line
          // with no shell metacharacter (and splits it on blanks) - so an
          // unfindable command dies silently, without sh's "not found"
          // landing on $stderr
          opts.shell = false;
          const toks = String(arguments[0]).trim().split(/[ \t]+/);
          arguments[0] = toks[0];
          arguments[1] = toks.slice(1).concat(arguments[1] || []);
        }
        res = child_process.spawnSync.apply(null, arguments);
        if (!platform.windows && res.status === null && res.error) {
          // a failed exec answers CRuby's shell-style status: 127
          // (ENOENT) / 126 (EACCES); ENOEXEC retries through the shell,
          // as CRuby's spawn does when the kernel refuses the binary
          const code = res.error.code || "EINVAL";
          if (code === "ENOEXEC") {
            opts.shell = "sh";
            let [c, a] = shell_join_call(arguments[0], arguments[1]);
            res = child_process.spawnSync(c, a, opts);
          } else {
            const o1 = decode_child_output(res.stdout), e1 = decode_child_output(res.stderr);
            return {
              status: code === "EACCES" || code === "EPERM" ? 126 : 127,
              pid: res.pid,
              error: code,
              stdout: o1.text,
              stderr: e1.text,
              stdout_raw: o1.raw,
              stderr_raw: e1.raw,
            };
          }
        }
        const out = decode_child_output(res.stdout), err = decode_child_output(res.stderr);
        return {
          status: res.status,
          signal: res.signal ?? null,
          pid: res.pid,
          error: res.error,
          stdout: out.text,
          stderr: err.text,
          stdout_raw: out.raw,
          stderr_raw: err.raw,
        };
      } else if (platform.windows) {
        res = child_process.spawn.apply(null, arguments);
        children[res.pid] = res;
        return { status: res.exitCode, pid: res.pid, error: null, stdout: "", stderr: "" };
      }
      // the sentinel command line: node's shell join semantics for the argv
      // form (quoted once, sh parses it exactly like `sh -c` would)
      let [line] = shell_join_call(arguments[0], arguments[1]);
      line = String(line);
      if (line.length > 100000) {
        // fall back to the plain async spawn for an oversized command line
        res = child_process.spawn.apply(null, arguments);
        children[res.pid] = res;
        return { status: null, pid: res.pid, error: null, stdout: "", stderr: "" };
      }
      // a command-array argv[0] rides an `exec -a` prefix, which the inner
      // sh applies when it parses and execs the command line
      let pre = "";
      if (opts.argv0) pre += "exec -a " + sh_quote(opts.argv0) + " ";
      if (pre) line = pre + line;
      const id = process.pid + "-" + err_seq++;
      const f = {
        script: path.join(SPAWN_TMP, `opal-spawn-${id}.sh`),
        status: path.join(SPAWN_TMP, `opal-spawn-${id}.st`),
        link: path.join(SPAWN_TMP, `opal-spawn-${id}.lk`),
        pidfile: path.join(SPAWN_TMP, `opal-spawn-${id}.pid`),
      };
      const stdio = opts.stdio;
      // keep every stdio entry (fd keys past 2 included); the child's
      // stderr stays the parent's - exec failures are caught by the
      // pre-exec check in the corelib, not by hijacking fd 2. (node skips
      // the holes of a sparse stdio array, so an fd at index 18 never
      // arrives unless the gaps carry explicit undefined entries)
      const stdio2 = stdio.slice ? stdio.slice() : [stdio[0], stdio[1], stdio[2]];
      for (let i = 0; i < stdio2.length; i++) if (!(i in stdio2)) stdio2[i] = undefined;
      let script =
        "#!/bin/sh\n" +
        'trap \'echo $? > "' +
        f.status +
        '"\' EXIT\n' +
        'trap \'kill -TERM $c 2>/dev/null; exit 143\' TERM INT HUP USR1 USR2\n';
      if (opts.env && opts.env !== process.env) {
        // an explicit environment replaces the inherited one (the
        // unsetenv_others: false merge already happened in the corelib)
        for (const k of Object.keys(process.env)) {
          if (!(k in opts.env) && /^[A-Za-z_][A-Za-z_0-9]*$/.test(k)) script += "unset " + k + "\n";
        }
        for (const k of Object.keys(opts.env)) {
          if (/^[A-Za-z_][A-Za-z_0-9]*$/.test(k)) script += "export " + k + "=" + sh_quote(opts.env[k]) + "\n";
        }
      }
      if (opts.cwd !== undefined && opts.cwd !== null) script += "cd " + sh_quote(opts.cwd) + " || exit 127\n";
      // (<&0 keeps stdin: a non-interactive shell sends an async job's
      // stdin to /dev/null, but the child must inherit the parent's fd 0)
      script += 'sh -c "$1" <&0 &\nc=$!\necho $c > "' + f.pidfile + '"\nwait $c\n';
      fs.writeFileSync(f.script, script);
      const sres = child_process.spawn("/bin/sh", [f.script, line], {
        stdio: stdio2,
        detached: !!opts.detached,
        // an explicit environment is exported by the script (the sentinel
        // starts empty so the inherited one cannot leak through); with no
        // explicit environment the sentinel just inherits node's
        env: opts.env && opts.env !== process.env ? {} : process.env,
      });
      if (sres.error) {
        spawn_cleanup(f);
        return { status: 127, pid: null, error: sres.error.code || "EINVAL", exec_subject: line, stdout: "", stderr: "" };
      }
      spawn_managed[sres.pid] = f;
      // the sentinel's own pid: its EXIT trap writes the status file, so its
      // being gone (not the command's) settles a status-file-less reap
      f.sentinel = sres.pid;
      // (a pgroup: true/0 child left the calling process group via node's
      // detached mode; Process.wait(0) - the calling group - must skip it)
      if (opts.detached) f.detached_group = true;
      // probe for exec failures (CRuby answers them before spawn returns).
      // Peek only: a fast clean exit stays managed so Process.wait can reap
      // it; only an exec failure is consumed here, because CRuby reaps the
      // child it raises for (its wait answers ECHILD afterwards). The entry
      // is re-keyed to the real command's pid first (the sentinel is an
      // invisible wrapper: pgrep -P and Process.kill target the command).
      let status = null,
        errcode = null,
        subject = null,
        real_pid = null;
      const deadline = Date.now() + SPAWN_PROBE_MS;
      for (;;) {
        if (real_pid === null) {
          let p = null;
          try {
            p = parseInt(fs.readFileSync(f.pidfile, "utf8").trim(), 10) || null;
          } catch {
            /* not written yet */
          }
          if (p) {
            real_pid = p;
            delete spawn_managed[sres.pid];
            spawn_managed[p] = f;
          }
        }
        const st = spawn_read_status(f.status);
        if (st !== null) {
          // a fast exit: the entry stays managed (Process.wait reaps it).
          // Exec failures (127/126) are answered synchronously by the
          // corelib's pre-exec check, so nothing is consumed here.
          break;
        }
        if (Date.now() >= deadline) break;
        spawn_poll_ms(2);
      }
      return { status, pid: real_pid || sres.pid, error: errcode, exec_subject: subject, stdout: "", stderr: "" };
    };
    platform.waitpid = (pid, flags) => spawn_waitpid(pid, flags);
    // Signal.trap keeps the handler AND the disposition mode, the way
    // CRuby's trap does: a block handler, IGNORE/SIG_IGN (dropped),
    // DEFAULT/SYSTEM/SIG_DFL (back to the startup/OS disposition) and
    // nil (CRuby 4 installs a DO-NOTHING handler - a self-signal survives
    // but trap answers nil afterwards). trap answers the previous entry:
    // the Proc, "IGNORE"/"DEFAULT", nil, or "DEFAULT" when nothing was
    // trapped (CRuby's own handler sits there from Init_signal).
    const trap_mode = (command) => {
      if (command == null || command === Opal.nil) return "ignore-nil";
      const name = typeof command === "string" ? command : command.$$is_string ? String(command) : null;
      if (name === "IGNORE" || name === "SIG_IGN") return "ignore";
      if (name === "DEFAULT" || name === "SYSTEM" || name === "SIG_DFL") return "default";
      return null;
    };
    platform.process_trap = (signal, command, block) => {
      if (block == Opal.nil) block = null;
      signal = "SIG" + signal;
      let last = traps[signal];
      if (last && last.fn) process.off(signal, last.fn);
      let entry = null;
      if (block) entry = { mode: "block", answer: block, fn: block };
      else {
        const mode = trap_mode(command);
        if (mode === "ignore") entry = { mode, answer: "IGNORE" };
        else if (mode === "ignore-nil") entry = { mode: "ignore", answer: null };
        else if (mode) entry = { mode, answer: "DEFAULT" };
        else if (command != null && command !== Opal.nil) {
          // a callable object (Method or a #call responder) - CRuby wraps it
          const obj = command;
          entry = { mode: "block", answer: block, fn: (s) => (typeof obj === "function" ? obj(s) : obj.$call(s)) };
        }
      }
      traps[signal] = entry;
      if (entry && entry.fn) process.on(signal, entry.fn);
      if (!last) return "DEFAULT";
      return last.fn ? last.fn : last.answer ?? null;
    };
    // Process.kill on our own pid runs the installed trap handler in the
    // caller's frame (CRuby's synchronous self-signal dispatch); the seam
    // reads what Kernel#trap installed - the handler, and its mode.
    platform.process_trap_get = (signal) => {
      const e = traps["SIG" + signal];
      return e && e.fn ? e.fn : null;
    };
    platform.process_trap_disposition = (signal) => {
      const e = traps["SIG" + signal];
      return e ? e.mode : null;
    };

    // IO.pipe
    // In process pipe, because Nodejs does not support real pipes synchonously, so lets emulate them.
    // For the Future: maybe can use unix sockets/named pipes for real IPC with cluster.fork() here.
    platform.pipes = { __proto__: null };

    class Pipe {
      static get_fd() {
        // Allocate a real FD, but don't actually use it for reading/writing.
        // It is still useful for stat or others though.
        let sep = path.sep,
          tmpdir = fs.mkdtempSync(os.tmpdir() + sep + "opal-pipe-emu-");
        return [fs.openSync(tmpdir + sep + "pipe", "wx+"), tmpdir];
      }
      constructor() {
        this.data_view = new DataView(new ArrayBuffer(0));
        this.write_pos = 0;
        [this.rfd, this.rtd] = Pipe.get_fd();
        [this.wfd, this.wtd] = Pipe.get_fd();
        this.rclosed = false;
        this.wclosed = false;
      }
      read(io_buffer, buffer_offset, count) {
        if (this.write_pos === 0) return 0; // nothing to read
        if (count == null) count = Infinity;
        let dv = io_buffer.data_view,
          i = 0,
          max_read = Math.min(this.write_pos, dv.byteLength - buffer_offset, count);
        for (; i < max_read; i++) {
          dv.setUint8(buffer_offset++, this.data_view.getUint8(i));
        }
        let buffer = this.data_view.buffer.slice(max_read);
        this.data_view = new DataView(buffer);
        this.write_pos -= max_read;
        return max_read;
      }
      write(io_buffer, buffer_offset, count, fd, nonblock) {
        if (count == null) count = Infinity;
        let dv = io_buffer.data_view,
          i = 0,
          max_write = Math.min(count, dv.byteLength - buffer_offset);
        if (max_write === 0) return 0; // nothing to write
        // (OS-pipe semantics: a write to a stream whose reading end was
        // closed answers EPIPE - CRuby's write(2) raises it too, SIGPIPE
        // being ignored - and a full pipe answers EAGAIN where a real
        // blocking write(2) would wait for a reader)
        const PIPE_CAPACITY = 65536; // Linux's pipe buffer
        if ((fd === this.rfd && this.wclosed) || (fd === this.wfd && this.rclosed))
          Opal.Kernel.$raise(Opal.Errno.EPIPE.$new());
        // (only an O_NONBLOCK fd answers the short write(2)/EAGAIN pair; a
        // blocking fd would wait for a reader, which the synchronous runner
        // cannot, so it gets the EAGAIN as the closest answer)
        let room = PIPE_CAPACITY - this.write_pos;
        // (a full pipe: an O_NONBLOCK fd answers the 0-length write(2) that
        // rb_io_write turns into the partial answer or the EAGAIN, while a
        // blocking one would wait for a reader the runner cannot pump)
        if (room <= 0) {
          if (nonblock) return 0;
          Opal.Kernel.$raise(Opal.IO.EAGAINWaitWritable.$new());
        }
        if (nonblock) {
          if (max_write > room) max_write = room;
        } else if (max_write > room) {
          Opal.Kernel.$raise(Opal.IO.EAGAINWaitWritable.$new());
        }
        if (this.write_pos + max_write > this.data_view.byteLength) {
          let buffer = this.data_view.buffer.transfer(this.data_view.byteLength + max_write);
          this.data_view = new DataView(buffer);
        }
        for (; i < max_write; i++) {
          this.data_view.setUint8(this.write_pos++, dv.getUint8(buffer_offset++));
        }
        return max_write;
      }
      close(fd) {
        if (fd === this.rfd && !this.rclosed) {
          this.rclosed = true;
          try {
            fs.closeSync(fd);
          } catch {}
          fs.rmSync(this.rtd, { recursive: true });
        } else if (!this.wclosed) {
          this.wclosed = true;
          try {
            fs.closeSync(fd);
          } catch {}
          fs.rmSync(this.wtd, { recursive: true });
        }
      }
      eof(fd) {
        if (fd === this.rfd) {
          return this.data_view.byteLength === 0;
        }
        return false;
      }
      get read_fd() {
        return this.rfd;
      }
      get write_fd() {
        return this.wfd;
      }
    }

    platform.io_pipe = () => {
      let pp = new Pipe();
      platform.pipes[pp.read_fd] = pp;
      platform.pipes[pp.write_fd] = pp;
      return [pp.read_fd, pp.write_fd];
    };
    platform.io_pipe_eof = (fd) => {
      if (platform.pipes[fd]) return platform.pipes[fd].eof(fd);
      return false;
    };
    // (CRuby's close/flush error surface asks whether the *other* end of a
    // pipe is already gone: the reading end of a writing fd (write(2) says
    // EPIPE) or the writing end of a reading fd (read(2) says EOF). The
    // SpawnPipe popen ends answer through their own half-close state.)
    platform.pipe_end_closed = (fd) => {
      let pp = platform.pipes[fd];
      if (!pp || !("rclosed" in pp)) return false;
      return fd === pp.wfd ? pp.rclosed : fd === pp.rfd ? pp.wclosed : false;
    };

    // IO.popen
    class SpawnPipe {
      constructor(buff_size, cmd, args, mode, options) {
        this.write_pos = 0;
        this.closed = false;
        this.options = options;
        [this.pfd, this.ptd] = Pipe.get_fd();
        if (options.err) {
          this.err = options.err;
          delete options.err;
        }
        if (Array.isArray(cmd)) {
          // (a pre-split argv array from the [[cmd, argv0], args] rename
          // form: exec it directly, the caller already built the sh -c line)
          this.cmd = cmd[0];
          this.args = cmd.slice(1);
        } else {
          [cmd, args] = shell_join_call(cmd, args);
          this.cmd = cmd;
          this.args = args;
        }
        if (this.err == "out") {
          // err: [:child, :out] merges like a shell's `2>&1`: ONE stream in
          // write order. spawnSync's separate stdout/stderr Buffers lose
          // the interleaving (the join is always stdout-then-stderr, which
          // breaks mspec's at_exit probes that read one merged result), so
          // do the merge at the fd level: `exec 2>&1` first, then exec the
          // command. The child then only ever answers on stdout.
          const sq = function (w) {
            return "'" + String(w).replace(/'/g, `'\\''`) + "'";
          };
          const script = this.args === null || this.args === undefined
            ? "exec 2>&1\nexec " + String(this.cmd)
            : "exec 2>&1\nexec " + [this.cmd].concat(this.args.map(sq)).join(" ");
          this.cmd = "/bin/sh";
          this.args = ["-c", script];
        }
        this.mode = mode;
        if (mode == "r") {
          // simply spawnSync and read data afterwards
          if (Array.isArray(this.args)) delete options.shell; // pre-split argv
          if (options.timeout === undefined) options.timeout = 15000;
          // (the same hang guard the deferred run uses: a looping child
          // cannot outlive the sync spawn)
                    this.chpr = child_process.spawnSync(this.cmd, this.args, options);
                    if (this.chpr.pid) popen_pids[this.chpr.pid] = true;
          if (this.chpr.stdout) {
            let length = this.chpr.stdout.byteLength;
            if (this.err == "out") length += this.chpr.stderr.byteLength;
            let a = new ArrayBuffer(length),
              u = new Uint8Array(a);
            this.chpr.stdout.copy(u);
            if (this.err == "out") this.chpr.stderr.copy(u, this.chpr.stdout.byteLength);
            this.data_view = new DataView(a);
            this.write_pos = a.byteLength;
          } else {
            this.data_view = new DataView(new ArrayBuffer(buff_size));
          }
        } else {
          // (duplex and write modes collect the input and run the child
          // through spawnSync when the stream is first read or closed: the
          // synchronous Ruby program never pumps the libuv loop, so an
          // async child's stdout data would never arrive in time)
          this.pending = [];
          this.pending_length = 0;
          this.running = false;
          this.write_done = false;
        }
      }
      _run() {
        if (this.running || this.mode === "r") return;
        this.running = true;
        let input = Buffer.concat(this.pending);
        this.pending = null;
        let opts = Object.assign({}, this.options);
        opts.input = input;
        opts.timeout = 15000; // a looping child cannot outlive the deferred run
        let res;
        try {
          res = child_process.spawnSync(this.cmd, this.args, opts);
        } catch {
          // ENOEXEC-style spawn failure: fall back to the async spawn so
          // the error surfaces the way it used to
          this.chpr = child_process.spawn(this.cmd, this.args, this.options);
          if (this.chpr.pid) popen_pids[this.chpr.pid] = true;
          return;
        }
        if (res.error) {
          throw new Error(res.error.message);
        }
        let length = res.stdout ? res.stdout.byteLength : 0;
        if (this.err == "out" && res.stderr) length += res.stderr.byteLength;
        let a = new ArrayBuffer(length), u = new Uint8Array(a);
        if (res.stdout) new Uint8Array(res.stdout.buffer, res.stdout.byteOffset, res.stdout.byteLength).forEach((b, i) => u[i] = b);
        if (this.err == "out" && res.stderr)
          new Uint8Array(res.stderr.buffer, res.stderr.byteOffset, res.stderr.byteLength).forEach((b, i) => u[length - res.stderr.byteLength + i] = b);
        this.data_view = new DataView(a);
        this.write_pos = length;
        this.chpr = { pid: res.pid, status: res.status, signal: res.signal, killed: false, stdin: null, stdout: null, stderr: null };
        if (res.pid) popen_pids[res.pid] = true;
        this.closed = true; // the child already ran to completion
      }
      half_close_write() {
        this.write_done = true;
        if (this.mode !== "r") this._run_safe();
      }
      _run_safe() {
        try { this._run(); } catch { /* the read path reports it */ }
      }
      get fd() {
        return this.pfd;
      }
      get popen_pid() {
        return this.chpr ? (this.chpr.pid ?? null) : null;
      }
      get pid() {
        return this.chpr ? (this.chpr.pid ?? null) : null;
      }
      read(io_buffer, buffer_offset, count) {
        if (this.mode !== "r") this._run_safe();
        if (this.write_pos === 0) return 0; // nothing to read
        if (count == null) count = Infinity;
        let dv = io_buffer.data_view,
          i = 0,
          max_read = Math.min(this.write_pos, dv.byteLength - buffer_offset, count);
        for (; i < max_read; i++) {
          dv.setUint8(buffer_offset++, this.data_view.getUint8(i));
        }
        let buffer = this.data_view.buffer.slice(max_read);
        this.data_view = new DataView(buffer);
        this.write_pos -= max_read;
        return max_read;
      }
      write(io_buffer, buffer_offset, count, fd) {
        if (this.mode === "r" || this.write_done) return -1;
        if (count == null) count = Infinity;
        let dv = io_buffer.data_view,
          i = 0,
          max_write = Math.min(count, dv.byteLength - buffer_offset);
        if (max_write === 0) return 0; // nothing to write
        // (the deferred child has not read anything yet, so the pending
        // input stands in for the pipe buffer's fill)
        if (this.pending_length >= 65536)
          Opal.Kernel.$raise(Opal.IO.EAGAINWaitWritable.$new());
        let buf = Buffer.alloc(max_write);
        for (; i < max_write; i++) buf[i] = dv.getUint8(buffer_offset + i);
        this.pending.push(buf);
        this.pending_length += max_write;
        return max_write;
      }
      eof(_fd) {
        // (a deferred child that has not run yet cannot be trusted to
        // be at EOF: it is still waiting for its input, like an open pipe)
        if (this.mode !== "r" && !this.running && this.pending.length === 0 && !this.write_done) return false;
        if (this.mode !== "r") this._run_safe();
        return this.write_pos < 1;
      }
      close(_fd) {
        if (this.mode !== "r") this._run_safe();
        if (!this.closed) {
          this.closed = true;
          try {
            if (this.chpr) this.chpr.kill();
          } catch {}
        }
        try {
          fs.closeSync(this.pfd);
        } catch {}
        fs.rmSync(this.ptd, { recursive: true });
        if (!this.chpr) return null;
        // A Process::Status-shaped answer for IO#close to drop into $?:
        // the exit code under the EXITED flag, or the terminating signal
        // under SIGNALED (a signal death - the run timeout's SIGTERM among
        // them - carries a null status on node's result object).
        const code = this.chpr.status ?? this.chpr.exitCode;
        if (code != null) return { status: code, flags: 4, signal: null };
        const sig = this.chpr.signal ? os.constants.signals[this.chpr.signal] || null : null;
        return { status: null, flags: sig === null ? 4 : 8, signal: sig };
      }
    }

    platform.io_popen = function (cmd, args, mode, options) {
      let pp = new SpawnPipe(1024, cmd, args, mode, options);
      platform.pipes[pp.fd] = pp;
      return [pp.fd, pp.pid];
    };

    // IO#close_write's half-close of a popen stream: the write end is shut
    // (the child sees EOF) while the read end stays open
    platform.io_half_close_write = function (fd) {
      const pp = platform.pipes[fd];
      if (pp && pp.half_close_write) pp.half_close_write();
    };

    // IO
    function emulate_ctx(c, t, x, path_name, perm) {
      if (c && x && fs.existsSync(path_name))
        Opal.Kernel.$raise(Opal.Errno.EEXIST, "file already exists, open '" + path_name + "'");
      if (c && !fs.existsSync(path_name)) fs.writeFileSync(path_name, "", { mode: perm });
      if (!c || x) platform.stat(path_name); // will raise if file doesn't exist
      if (t) platform.truncate(path_name, 0);
    }
    function emulated_flags_to_mode(flags, path_name, perm) {
      const o = Opal.File.Constants;
      let a = flags & o.APPEND,
        c = flags & o.CREAT,
        rw = flags & o.RDWR,
        t = flags & o.TRUNC,
        w = flags & o.WRONLY,
        x = flags & o.EXCL;
      if (rw && w) Opal.Kernel.$raise(Opal.IOError, "illegal mode");
      emulate_ctx(c, t, x, path_name, perm);
      // now choose the closest mode, that doesn't mess up the file
      if (a && !rw && w) return "a";
      if (a && rw && !w) return "a+";
      if (!a && (rw || w)) return "r+";
      if (!a && !rw && !w) return "r";
    }
    function flags_to_mode(flags) {
      const o = Opal.File.Constants;
      if (flags === (o.APPEND | o.CREAT | o.EXCL | o.RDWR)) return "ax+";
      if (flags === (o.APPEND | o.CREAT | o.RDWR)) return "a+";
      if (flags === (o.APPEND | o.CREAT | o.EXCL | o.WRONLY)) return "ax";
      if (flags === (o.APPEND | o.CREAT | o.WRONLY)) return "a";
      if (flags === (o.RDWR | o.CREAT | o.EXCL | o.TRUNC)) return "wx+";
      if (flags === (o.RDWR | o.CREAT | o.TRUNC)) return "w+";
      if (flags === (o.WRONLY | o.CREAT | o.EXCL | o.TRUNC)) return "wx";
      if (flags === (o.WRONLY | o.CREAT | o.TRUNC)) return "w";
      if (flags === o.RDWR) return "r+";
      if (flags === o.RDONLY) return "r";
    }

    platform.io_close = (fd) => {
      if (fd < 3) return; // closing fd < 3 will confuse node, so we don't do it
      if (platform.pipes[fd]) {
        let status = platform.pipes[fd].close(fd);
        delete platform.pipes[fd];
        return status;
      } else {
        // Guard against double close from shared fd.
        // This can happen e.g. via ::IO#reopen.
        try {
          fs.closeSync(fd);
        } catch {}
      }
    };
    platform.io_fdatasync = (fd) => {
      if (fd > 2) action(fs.fdatasyncSync, fd);
    };
    platform.io_fstat = (fd) => action(fs.fstatSync, fd);
    platform.io_fsync = (fd) => {
      if (fd > 2) action(fs.fsyncSync, fd);
    };
    platform.io_open = (fd) => {
      let tty = false,
        pipe = false,
        file = false,
        channel;
      if (fd == 0) channel = process.stdin;
      else if (fd == 1) channel = process.stdout;
      else if (fd == 2) channel = process.stderr;
      tty = channel ? channel.isTTY : false;
      if (fd < 3) pipe = !tty;
      if (platform.pipes[fd]) {
        file = false;
        pipe = true;
      } else {
        try {
          file = fs.fstatSync(fd).isFile();
        } catch {}
      }
      // (a popen stream answers its class marker here, so the Ruby side can
      // ask for the write-end half-close; the pid may not exist yet when the
      // child spawn is deferred)
      return [tty, pipe, file, platform.pipes[fd]?.half_close_write ? "spawn" : null];
    };
    platform.io_open_path = (path_name, flags, perm) => {
      let mode = flags_to_mode(flags);
      if (!mode) mode = emulated_flags_to_mode(flags, path_name, perm);
      return action(fs.openSync, path_name, mode, perm);
    };
    platform.io_read = (fd, io_buffer, buffer_offset, pos, count, is_file) => {
      let pp = platform.pipes[fd];
      if (pp) return pp.read(io_buffer, buffer_offset, count);
      if (is_file) return action(fs.readSync, fd, io_buffer.data_view, buffer_offset, count, pos);
      while (true) {
        try {
          return action(fs.readSync, fd, io_buffer.data_view, buffer_offset, count);
        } catch (e) {
          if (e instanceof Opal.Errno.EAGAIN) {
            if (Opal.gvars["!"] === e) {
              if (Opal.exceptions.length > 0) Opal.gvars["!"] = Opal.exceptions.pop();
              else Opal.gvars["!"] = Opal.nil;
            }
            platform.sleep(0.01); // 10ms
          } else throw e;
        }
      }
    };
    platform.io_tty_goto = (fd, col, lin) => {};
    // io/console tty primitives. opal/io/console.rb gates its termios methods
    // on platform.ioctl; node's driver answers their real work through these:
    // winsize comes from node's TTY getters (rows/columns), raw mode toggles
    // the tty stream so fs.readSync(0) hands over one key at a time, and the
    // reads themselves stay on platform.io_read.
    platform.ioctl = true;
    platform.tty_isatty = (fd) => {
      const channel = fd === 0 ? process.stdin : fd === 1 ? process.stdout : fd === 2 ? process.stderr : null;
      return !!(channel && channel.isTTY);
    };
    platform.tty_winsize = (fd) => {
      const channel = fd === 0 ? process.stdin : fd === 1 ? process.stdout : fd === 2 ? process.stderr : null;
      if (!channel || !channel.isTTY) return null;
      // A tty with no winsize set answers [0, 0] there, as CRuby's ioctl does.
      return [channel.rows || 0, channel.columns || 0];
    };
    platform.tty_raw = (fd, on) => {
      // setRawMode exists only on the stdin tty; raw output is not a thing.
      if (fd !== 0 || !process.stdin.isTTY || !process.stdin.setRawMode) return false;
      process.stdin.setRawMode(!!on);
      return true;
    };
    platform.fd_flags = (fd) => {
      // the access mode bits of a descriptor, for the mode check io.c does
      // with F_GETFL; null when /proc cannot answer (non-Linux or bad fd)
      try {
        const info = fs.readFileSync('/proc/self/fdinfo/' + fd, 'utf8');
        const m = /^flags:[ \t]*([0-9a-f]+)/im.exec(info);
        return m ? parseInt(m[1], 16) : null;
      } catch {
        return null;
      }
    };

    platform.std_writable = {};
    platform.io_write = (fd, io_buffer, buffer_offset, pos, count) => {
      let data = io_buffer.data_view;
      // Also in theory its possible to use fs.writeSync for std*, but in reality that works only half the time and
      // causes problems.
      if (0 < fd && fd < 3) {
        // (an out/err: :close child carries a descriptor that refuses the
        // write; process.stderr would swallow the error, while fs.writeSync
        // answers the EBADF the Ruby layer turns into the IOError CRuby's
        // child raises. The writability probe is a 0-byte write.)
        if (platform.std_writable[fd] === undefined) {
          try {
            fs.writeSync(fd, Buffer.alloc(0));
            platform.std_writable[fd] = true;
          } catch {
            platform.std_writable[fd] = false;
          }
        }
        if (!platform.std_writable[fd])
          return action(fs.writeSync, fd, data, buffer_offset, count, pos);
        if (buffer_offset > 0 || data.byteLength > count) data = new DataView(data.buffer, buffer_offset, count);
        if (fd === 1) process.stdout.write(data, "utf8", () => {});
        else if (fd === 2) process.stderr.write(data, "utf8", () => {});
        return data.byteLength;
      }
      let pp = platform.pipes[fd];
      if (pp) return pp.write(io_buffer, buffer_offset, count, fd, pp.nonblock);
      return action(fs.writeSync, fd, data, buffer_offset, count, pos);
    };

    // File
    platform.file_lutime = (file_name, atime, mtime) => action(fs.lutimesSync, file_name, atime, mtime);
    if (!platform.windows) {
      platform.file_mkfifo = (file_name, mode) => {
        let mode_s = mode.toString(8);
        if (mode_s.length > 3) mode_s = mode_s.slice(mode_s.length - 3);
        let res = child_process.spawnSync("mkfifo", ["-m", mode_s, file_name]);
        return res.status;
      };
    }
    platform.file_realpath = (path_name, sep) => {
      return action(fs.realpathSync, path_name).replaceAll(path.sep, sep);
    };
    platform.file_utime = (file_name, atime, mtime) => action(fs.utimesSync, file_name, atime, mtime);

    // Dir
    // As node cannot handle dirs with file descriptors, we need to emulate them.
    // The fd number still has to come out of the process's real fd table: a
    // private counter starting at 1 put the first Dir at $stdout's number, so
    // Dir.fchdir($stdout.fileno) found that Dir in the table instead of
    // answering ENOTDIR (and Dir.fchdir could find a File's fd the same way).
    // A placeholder fd - the way Pipe.get_fd() allocates one - keeps the two
    // fd spaces from overlapping.
    let directories = { __proto__: null, last: 0 };
    // (Errno is autoloaded: reach it the way action() does)
    const errno_class = (code) => Opal.Object.$const_get("Errno").$const_get(code);
    let dir_placeholder_path = null;
    const dir_placeholder_fd = () => {
      try {
        return fs.openSync('/dev/null', 'r');
      } catch {
        if (dir_placeholder_path === null)
          dir_placeholder_path = fs.mkdtempSync(path.join(os.tmpdir(), "opal-dir-emu-")) + path.sep + "fd";
        return fs.openSync(dir_placeholder_path, "w");
      }
    };
    platform.dir_close = (fd) => {
      let dir = directories[fd];
      if (!dir || dir.dirp.closed) {
        // already gone (or a for_fd twin closed the shared DIR*): CRuby's
        // closedir answers EBADF, which the corelib close raises
        if (dir && dir.ph !== null) try { fs.closeSync(dir.ph); } catch { /* already gone */ }
        return null;
      }
      dir.handle.closeSync();
      if (dir.ph !== null) try { fs.closeSync(dir.ph); } catch { /* already gone */ }
      dir.dirp.closed = true;
      delete directories[fd];
      return true;
    };
    platform.dir_home = () => os.homedir();
    platform.dir_open = (dir_name) => {
      let handle = action(fs.opendirSync, dir_name);
      // (an exhausted fd table falls back to the old private numbering rather
      // than failing the open)
      let ph = null;
      try {
        ph = dir_placeholder_fd();
      } catch { /* EMFILE/ENFILE: fall back */ }
      let fd = ph === null ? ++directories.last : ph;
      // the dirp object is the DIR* the fd stands for: Dir.for_fd shares it
      directories[fd] = { __proto__: null, handle: handle, dirp: { closed: false }, eof: false, dot: false, dotdot: false, ph: ph };
      return fd;
    };
    platform.dir_next = (fd) => {
      let dir = directories[fd];
      if (!dir) return;
      let entry = !dir.eof ? dir.handle.readSync() : null;
      if (entry) return entry.name;
      else dir.eof = true;
      if (!dir.dot) {
        dir.dot = true;
        return ".";
      }
      if (!dir.dotdot) {
        dir.dotdot = true;
        return "..";
      }
    };
    platform.dir_dup = (fd) => {
      // Dir.for_fd: like CRuby's dir_fd, the new Dir keeps the very fd and
      // shares the DIR* behind it - the walk position and the close are one
      // object, and the second close answers EBADF.
      let dir = directories[fd];
      if (!dir || dir.dirp.closed) return null;
      return fd;
    };
    platform.dir_path = (fd) => {
      // Dir.fchdir/for_fd need the path behind an fd. Node has no fchdir, so
      // the emulated Dir fds answer from the table above and real fds are
      // resolved through fstat + /proc. The errors carry the bare "fchdir"
      // subject: SystemCallError prepends strerror itself.
      let dir = directories[fd];
      if (dir) {
        if (dir.dirp.closed)
          Opal.Kernel.$raise(errno_class("EBADF").$new("fchdir"));
        return dir.handle.path;
      }
      // (Errno is autoloaded: reach it the way action() does)
      let target = null, stat_ok = false, is_dir = false;
      try {
        let st = fs.fstatSync(fd);
        stat_ok = true;
        is_dir = st.isDirectory();
        if (is_dir) target = fs.realpathSync(`/proc/self/fd/${fd}`);
      } catch { /* fstat failed: EBADF below */ }
      if (stat_ok && !is_dir) {
        // fstat answered, but the fd is a regular file, pipe or socket
        Opal.Kernel.$raise(errno_class("ENOTDIR").$new("fchdir"));
      }
      if (target) return target;
      Opal.Kernel.$raise(errno_class("EBADF").$new("fchdir"));
    };
    platform.dir_rewind = (fd) => {
      let dir = directories[fd];
      dir.handle = action(fs.opendirSync, dir.handle.path);
      dir.eof = dir.dot = dir.dotdot = false;
    };
    platform.dir_wd = () => process.cwd();

    // And finally, load and compile ruby files
    // This is called from Opal.load or Opal.require and facilitates direct loading of files, just like the former
    // stdlib/nodejs/require did. It could or should however respect LOAD_PATH, but thats for the future.
    const BOOT_TIME = Date.now();
    platform.load_file = function (normalized_path) {
      if (!Opal.Opal.Compiler) {
        // A load failure is a LoadError in CRuby; a raw JS Error here would
        // escape every Ruby rescue and reach the uncaught handler as an
        // object with no .nil?, so raise the Ruby class (the missing-file
        // branch below already does).
        Opal.raise(Opal.LoadError, "file '" + normalized_path + "' cannot be loaded, please require 'opal-parser' first");
      }
      // Opal.normalize dropped the leading "/" of an absolute require path
      // (runtime_loader's search does the same dance): read the rooted file
      // but compile under the normalized name, which is where boot.js will
      // look for the module.
      var read_path = normalized_path;
      if (!fs.existsSync(read_path) || !fs.statSync(read_path).isFile()) read_path += ".rb";
      if (!fs.existsSync(read_path) || !fs.statSync(read_path).isFile()) {
        var rooted = "/" + normalized_path;
        if (fs.existsSync(rooted) && fs.statSync(rooted).isFile()) read_path = rooted;
        else if (fs.existsSync(rooted + ".rb") && fs.statSync(rooted + ".rb").isFile()) read_path = rooted + ".rb";
        else read_path = null;
      }
      // CRuby's require/load answer LoadError for a file that is not there
      // (the action() wrapper would raise the raw ENOENT otherwise).
      if (read_path === null) {
        Opal.raise(Opal.LoadError, "cannot load such file -- " + normalized_path);
      }
      let ruby = action(fs.readFileSync, read_path).toString();
      // CRuby's load re-reads the file every time; the expensive part is the
      // compile, so skip it when the module already registered under this
      // name holds exactly this source (a repeated load of an unchanged file
      // just runs the registered module again). For a module that was baked
      // at build time there is no recorded source: treat it as current when
      // the file has not been touched since this process booted, so build-
      // time compile flags (-A, source locations, spec specials) are never
      // silently replaced by a plain runtime compile.
      if (Opal.modules[normalized_path]) {
        const seen = platform.loaded_sources;
        if (seen && seen.get(normalized_path) === ruby) return;
        if ((!seen || !seen.has(normalized_path)) && fs.statSync(read_path).mtimeMs < BOOT_TIME) return;
      }
      const compiler = Opal.Opal.Compiler.$new(ruby, new Map().set("requirable", true).set("file", normalized_path)
          .set("absolute_path", path.resolve(read_path))
          .set("coverage", !!(Opal.coverage && Opal.coverage.compile_enabled))
          .set("coverage_path", path.resolve(read_path)));
      const js = compiler.$compile();
      const requires = compiler.$requires();
      for (const req_path of requires) {
        // The compiled body's requires run as plain `require`s, so a feature
        // already required (or already present as a bundled/stub module) must
        // not be re-read: mspec's spec_helper chain names things the build
        // resolved differently, and a bare "mspec" even lands on a directory.
        var normalized_req = Opal.normalize(req_path);
        if (Opal.require_table[normalized_req] || Opal.modules[normalized_req]) continue;
        platform.load_file(req_path);
      }
      eval(js);
      (platform.loaded_sources ??= new Map()).set(normalized_path, ruby);
    };
  });
}
