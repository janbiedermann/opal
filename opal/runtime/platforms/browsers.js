//
// Browsers, Chrome, Firefox, Safari and others
//

if (Opal.platform.is_browser) {
Opal.queue(function() {

// used vars
const platform = Opal.platform;

// RUBY_PLATFORM and some OS dependent switches
if (navigator.userAgent.includes("Windows")) {
  platform.ruby_platform = "opal mswin";
  platform.windows = true;
  platform.fs_casefold = true;
  platform.null_device = "NUL";
  platform.sysconfdir = Opal.nil;
  platform.alt_sep = "\\";
  platform.path_sep = ";";
} else {
  platform.ruby_platform = (navigator.userAgent.includes("Linux")) ? "opal linux" : "opal";
  platform.windows = false;
  platform.fs_casefold = false;
  platform.null_device = "/dev/null";
  platform.sysconfdir = "/etc"
  platform.path_sep = ":";
}

// Some platform info
platform.sysname = ()=>platform.name;
// Browsers have no fds and no fcntl: the three standard descriptors are
// the console, with CRuby's usual directions (the mode-less IO.new(fd)
// default and the mode refusal in io_open both consult this).
platform.fd_flags = (fd) => (fd === 0 ? 0 : fd === 1 || fd === 2 ? 1 : null);

if (navigator.userAgent.includes("Linux")) {
  // sys/resource.h; RLIM_INFINITY rounds to the even double 2**64, past JS
  // integers (Opal still answers Integer for it, and no spec checks the
  // exact value on Linux)
  platform.PRIO_PROCESS = 0;
  platform.PRIO_PGRP = 1;
  platform.PRIO_USER = 2;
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
}

// Exit
platform.exit = function(status) {
  if (window.OPAL_EXIT_CODE === "noexit") {
    // Special support for CDP runners, chrome and firefox.
    // The first call to platform.exit should save an exit code.
    // Then we send an event to Chrome CDP Interface that we are finished
    // All further invocations must be ignored.
    window.OPAL_EXIT_CODE = status;
    window.alert("opalheadlessbrowserexit");
  } else if (Opal.gvars?.DEBUG) {
    console.log('Exited with status ' + status) ;
  }
};

// Sleep
if ((typeof(Opal.global.Atomics) === "object") && (typeof(Opal.global.SharedArrayBuffer) === "function")) {
  platform.sleep = platform.sleep_atomics;
}

// Crypto
platform.crypto_get_random_values = (buffer) => crypto.getRandomValues(buffer);

// ARGV
platform.argv = [location.pathname];
(new URLSearchParams(location.search)).forEach((k, v)=>platform.argv.push(k + '=' + v));

// IO
let text_decoder = new TextDecoder('utf8');
platform.io_close = ()=>{};
platform.io_open = (_fd)=>false;
platform.io_write = (fd, io_buffer, buffer_offset, _pos, count)=>{
  // if (typeof(window.OPAL_CDP_SHARED_SECRET) !== "undefined") {
  //   // support for Cli Runners
  //   platform.fs.writeFileSync = function(path, data) {
  //     var http = new XMLHttpRequest();
  //     http.open("POST", "/File.write");
  //     http.setRequestHeader("Content-Type", "application/json");
  //     // Failure is not an option
  //     http.send(JSON.stringify({filename: path, data: data, secret: window.OPAL_CDP_SHARED_SECRET}));
  //   };
  // }
  if (fd > 2) return platform.not_implemented("IO for fd > 2");
  let data;
  if (buffer_offset || count < io_buffer.data_view.byteLength)
    data = io_buffer.data_view.buffer.slice(buffer_offset, buffer_offset + count);
  else
    data = io_buffer.data_view.buffer;
  if (fd == 1) console.log(text_decoder.decode(data));
  else if (fd == 2) console.warn(text_decoder.decode(data));
  return count;
};

// File

// Dir

});}
