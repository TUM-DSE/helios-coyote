{
  description = "Coyote integration for the Helios QEC decoder";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    flake-utils.url = "github:numtide/flake-utils";
    coyote = {
      url = "github:taugoust/Coyote";
      flake = false;
    };
    coyote-nix.url = "git+ssh://git@github.com/TUM-DSE/coyote-nix.git";
    coyote-nix.inputs.nixpkgs.follows = "nixpkgs";
    pycoyote.url = "git+ssh://git@github.com/TUM-DSE/pyCoyote.git?submodules=1";
    doctor-cluster-xilinx.url = "git+ssh://git@github.com/TUM-DSE/doctor-cluster-xilinx.git";
    xdb.url = "github:taugoust/xdb";
  };

  outputs =
    inputs@{
      nixpkgs,
      flake-utils,
      coyote,
      pycoyote,
      xdb,
      ...
    }:
    let
      coyoteNix = inputs."coyote-nix";
      doctorClusterXilinx = inputs."doctor-cluster-xilinx";
      linuxSystems = builtins.filter (
        system: builtins.match ".*-linux" system != null
      ) flake-utils.lib.defaultSystems;
    in
    flake-utils.lib.eachSystem linuxSystems (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
        lib = pkgs.lib;
        isX86_64 = pkgs.stdenv.hostPlatform.isx86_64;
        coyoteRoot = coyote;
        doctor = doctorClusterXilinx.lib.mkXilinxContext { inherit pkgs system; };
        xilinxShareRoot = doctor.xilinxShareRoot;
        driverKernels = doctor.driverKernels;

        tools = coyoteNix.lib.mkTools {
          inherit pkgs coyoteRoot xilinxShareRoot;
          platforms = linuxSystems;
        };
        mkApp = coyoteNix.lib.mkApp;
        pycoyotePackage = pycoyote.lib.mkPyCoyotePackage {
          inherit pkgs coyoteRoot;
          pycoyoteSrc = pycoyote.outPath;
          python = pkgs.python312;
        };

        hwSource = lib.fileset.toSource {
          root = ./hw;
          fileset = lib.fileset.unions [
            ./hw/CMakeLists.txt
            ./hw/constraints
            ./hw/src
          ];
        };

        heliosHost = pkgs.stdenv.mkDerivation {
          pname = "helios-coyote-host";
          version = "0.1.0";
          src = ./sw;

          nativeBuildInputs = with pkgs; [
            cmake
            gnumake
            pkg-config
            patchelf
          ];
          buildInputs = with pkgs; [ boost ];

          COYOTE_ROOT = coyoteRoot;
          cmakeFlags = [
            "-DCMAKE_POLICY_VERSION_MINIMUM=3.10"
            "-DCMAKE_POLICY_DEFAULT_CMP0167=OLD"
          ]
          ++ lib.optionals (!isX86_64) [ "-DEN_AVX=0" ];

          installPhase = ''
            runHook preInstall

            mkdir -p $out/bin $out/lib $out/libexec
            install -m755 helios-host $out/libexec/helios-host

            cat > $out/bin/helios-host <<EOF
            #!${pkgs.runtimeShell}
            set -euo pipefail

            # Coyote uses Boost interprocess named mutexes backed by /dev/shm/sem.*.
            # With a normal umask they can be created as 0644, which blocks other
            # users from opening the same vFPGA lock. Make stale mutexes owned by
            # this user shareable, and create future ones with group/other write
            # permission.
            for sem in /dev/shm/sem.mutex_dev_* /dev/shm/sem.reconfig_mtx; do
              [ -e "\$sem" ] || continue
              if [ -O "\$sem" ]; then
                chmod a+rw "\$sem" 2>/dev/null || true
              fi
            done
            umask 000
            exec $out/libexec/helios-host "\$@"
            EOF
            chmod +x $out/bin/helios-host

            copied=0
            while IFS= read -r -d $'\0' lib; do
              cp -d "$lib" $out/lib/
              copied=$((copied + 1))
            done < <(find . \( -type f -o -type l \) -path '*/coyote/*.so*' -print0)

            if [ "$copied" -eq 0 ]; then
              echo "ERROR: no Coyote shared libraries were found under the build tree." >&2
              exit 1
            fi

            lib_path="$out/lib:${
              lib.makeLibraryPath [
                pkgs.boost
                pkgs.stdenv.cc.cc
              ]
            }"
            patchelf --set-rpath "$lib_path" $out/libexec/helios-host

            for so in $out/lib/*.so*; do
              [ -e "$so" ] || continue
              if [ -f "$so" ]; then
                patchelf --set-rpath "$lib_path" "$so" || true
              fi
            done

            runHook postInstall
          '';

          meta = {
            description = "Helios-in-Coyote";
            mainProgram = "helios-host";
            platforms = linuxSystems;
          };
        };

        heliosHwPackages = lib.optionalAttrs isX86_64 (
          coyoteNix.lib.mkCoyoteBoardPackages {
            inherit
              pkgs
              tools
              coyoteRoot
              hwSource
              xilinxShareRoot
              ;
            xilinxShell = doctor.xilinxShell;
            pnamePrefix = "helios";
            projectName = "helios-coyote";
            boards = {
              u280 = {
                inherit (doctor.boards.u280) xilinxVersion simXilinxVersion;
              };
              v80 = {
                inherit (doctor.boards.v80) xilinxVersion simXilinxVersion;
              };
            };
          }
        );

        coyoteDriverPackages = lib.optionalAttrs isX86_64 (
          coyoteNix.lib.mkCoyoteDriverPackages {
            inherit pkgs coyoteRoot driverKernels;
            inherit (doctor) targetPlatforms;
          }
        );

        packagePath = packageName: path: "${heliosHwPackages.${packageName}}/${path}";

        xdbPackage = xdb.packages.${system}.default;
        mkXdbWrapper =
          simXilinxVersion:
          pkgs.writeShellApplication {
            name = "xdb";
            text = ''
              for arg in "$@"; do
                if [ "$arg" = "sim" ]; then
                  export COYOTE_NIX_XILINX_VERSION="${simXilinxVersion}"
                  break
                fi
              done
              exec ${xdbPackage}/bin/xdb "$@"
            '';
          };

        hwServerPortShell = ''
          helios_hw_server_port() {
            if [ -n "''${COYOTE_NIX_HW_SERVER_PORT:-}" ]; then
              printf '%s\n' "$COYOTE_NIX_HW_SERVER_PORT"
              return 0
            fi
            if [ -n "''${HW_SERVER_PORT:-}" ]; then
              printf '%s\n' "$HW_SERVER_PORT"
              return 0
            fi

            case "''${FDEV_NAME:-''${COYOTE_NIX_PLATFORM:-}}" in
              v80|*v80*|versal|*versal*) printf '%s\n' 3122 ;;
              *) printf '%s\n' 3121 ;;
            esac
          }
        '';

        hwServerLogShell = ''
          helios_prepare_hw_server_log() {
            local log_path="$1"
            local fallback_path="''${2:-}"

            mkdir -p "$(dirname "$log_path")" 2>/dev/null || true
            if : >>"$log_path" 2>/dev/null; then
              chmod a+rw "$log_path" 2>/dev/null || true
              printf '%s\n' "$log_path"
              return 0
            fi

            if [ -n "$fallback_path" ] && [ "$fallback_path" != "$log_path" ]; then
              mkdir -p "$(dirname "$fallback_path")"
              : >>"$fallback_path"
              chmod a+rw "$fallback_path" 2>/dev/null || true
              echo "hw_server: log $log_path is not writable; using $fallback_path" >&2
              printf '%s\n' "$fallback_path"
              return 0
            fi

            echo "ERROR: hw_server log is not writable: $log_path" >&2
            return 1
          }
        '';

        hwServer = pkgs.writeShellApplication {
          name = "hw_server";
          runtimeInputs = [ pkgs.coreutils ];
          text = ''
            case "''${1:-}" in
              -h|--help|-help)
                exec ${tools.hw_server}/bin/hw_server "$@"
                ;;
            esac

            ${hwServerPortShell}
            ${hwServerLogShell}

            umask 000

            has_log_file=0
            has_server_url=0
            extra_args=()
            user_args=()
            hw_server_port="$(helios_hw_server_port)"
            fallback_hw_server_log="''${TMPDIR:-/tmp}/hw_server-$(id -u)-$hw_server_port.log"

            while [ "$#" -gt 0 ]; do
              case "$1" in
                -L)
                  has_log_file=1
                  user_args+=("$1")
                  shift
                  if [ "$#" -eq 0 ]; then
                    echo "ERROR: -L requires a log path" >&2
                    exit 1
                  fi
                  if [ "$1" = "-" ]; then
                    user_args+=("$1")
                  else
                    hw_server_log="$(helios_prepare_hw_server_log "$1" "$fallback_hw_server_log")"
                    user_args+=("$hw_server_log")
                  fi
                  ;;
                -L*)
                  has_log_file=1
                  hw_server_log="''${1#-L}"
                  if [ "$hw_server_log" = "-" ]; then
                    user_args+=("$1")
                  else
                    hw_server_log="$(helios_prepare_hw_server_log "$hw_server_log" "$fallback_hw_server_log")"
                    user_args+=("-L$hw_server_log")
                  fi
                  ;;
                -s)
                  has_server_url=1
                  user_args+=("$1")
                  shift
                  if [ "$#" -eq 0 ]; then
                    echo "ERROR: -s requires a server URL" >&2
                    exit 1
                  fi
                  user_args+=("$1")
                  ;;
                -s*)
                  has_server_url=1
                  user_args+=("$1")
                  ;;
                *)
                  user_args+=("$1")
                  ;;
              esac
              shift
            done

            if [ "$has_log_file" -eq 0 ]; then
              if [ -n "''${HW_SERVER_LOG:-}" ]; then
                hw_server_log="$HW_SERVER_LOG"
              elif [ -n "''${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && [ -w "$XDG_RUNTIME_DIR" ]; then
                hw_server_log="$XDG_RUNTIME_DIR/hw_server-$hw_server_port.log"
              else
                hw_server_log="$fallback_hw_server_log"
              fi

              hw_server_log="$(helios_prepare_hw_server_log "$hw_server_log" "$fallback_hw_server_log")"
              extra_args+=("-L$hw_server_log")
            fi

            if [ "$has_server_url" -eq 0 ]; then
              extra_args+=("-s" "tcp::$hw_server_port")
            fi

            exec ${tools.hw_server}/bin/hw_server "''${extra_args[@]}" "''${user_args[@]}"
          '';
        };

        legacyHwServerLog = "/tmp" + "/hw_server.log";

        programCli = tools.mkTool {
          name = "program-cli";
          description = "Program FPGA via Vivado batch. Defaults can be supplied by the consuming project.";
          runtimeInputs = [
            pkgs.util-linux
            tools.vivado
            hwServer
          ];
          body =
            builtins.replaceStrings
              [
                ''
                  program_lock_dir="''${COYOTE_NIX_PROGRAM_LOCK_DIR:-/tmp/coyote-program-cli.lock}"
                  program_lock_acquired=0
                ''
                ''
                  cleanup_program_cli() {
                    if [ -n "$vivado_pid" ] && kill -0 "$vivado_pid" 2>/dev/null; then
                      kill "$vivado_pid" 2>/dev/null || true
                      wait "$vivado_pid" 2>/dev/null || true
                    fi

                    if [ -n "$hw_server_pid" ] && kill -0 "$hw_server_pid" 2>/dev/null; then
                      kill "$hw_server_pid" 2>/dev/null || true
                      wait "$hw_server_pid" 2>/dev/null || true
                    fi

                    if [ -n "$tcl_file" ] && [ -f "$tcl_file" ]; then
                      rm -f "$tcl_file"
                    fi

                    if [ "$program_lock_acquired" = "1" ] && [ -d "$program_lock_dir" ]; then
                      rm -rf "$program_lock_dir" 2>/dev/null || true
                    fi
                  }
                ''
                ''
                  find_foreign_hw_servers() {
                    local current_uid pid pid_uid info

                    current_uid="$(id -u)"
                    for pid in $(pgrep -x hw_server || true); do
                      pid_uid="$(ps -o uid= -p "$pid" 2>/dev/null | awk '{print $1}' || true)"
                      [ -n "$pid_uid" ] || continue

                      if [ "$pid_uid" != "$current_uid" ]; then
                        info="$(ps -o user= -o pid= -o args= -p "$pid" 2>/dev/null || true)"
                        if [ -n "$info" ]; then
                          printf '%s\n' "$info"
                        else
                          printf 'uid=%s pid=%s hw_server\n' "$pid_uid" "$pid"
                        fi
                      fi
                    done
                  }
                ''
                ''
                  stop_own_hw_servers() {
                    local current_uid pid pid_uid remaining_pids attempts
                    local own_pids=()

                    current_uid="$(id -u)"
                    for pid in $(pgrep -x hw_server || true); do
                      pid_uid="$(ps -o uid= -p "$pid" 2>/dev/null | awk '{print $1}' || true)"
                      [ -n "$pid_uid" ] || continue

                      if [ "$pid_uid" = "$current_uid" ]; then
                        own_pids+=("$pid")
                      fi
                    done

                    if [ "''${#own_pids[@]}" -eq 0 ]; then
                      return 0
                    fi

                    echo "Stopping existing hw_server process(es): ''${own_pids[*]}"
                    kill "''${own_pids[@]}" 2>/dev/null || true

                    attempts=0
                    while [ "$attempts" -lt 10 ]; do
                      remaining_pids=()
                      for pid in "''${own_pids[@]}"; do
                        if kill -0 "$pid" 2>/dev/null; then
                          remaining_pids+=("$pid")
                        fi
                      done

                      if [ "''${#remaining_pids[@]}" -eq 0 ]; then
                        return 0
                      fi

                      sleep 0.2
                      attempts=$((attempts + 1))
                    done

                    echo "ERROR: hw_server process(es) did not exit after SIGTERM: ''${remaining_pids[*]}" >&2
                    echo "Refusing to force-kill them; another programming/debug session may be active." >&2
                    echo "Stop them manually if they are stale, then retry program-cli." >&2
                    exit 1
                  }
                ''
                ''
                  hw_server -s tcp::3121 >${legacyHwServerLog} 2>&1 &
                  hw_server_pid="$!"
                  sleep 2

                  if ! kill -0 "$hw_server_pid" 2>/dev/null; then
                    echo "ERROR: hw_server exited before programming started." >&2
                    echo "hw_server log:" >&2
                    sed 's/^/  /' ${legacyHwServerLog} >&2 || true
                    exit 1
                  fi
                ''
                ''
                  if {$argc < 2} {
                    puts "Usage: vivado -mode batch -source <tcl> -tclargs <image> <part_hint>"
                    exit 1
                  }
                  set image  [lindex $argv 0]
                  set needle [string tolower [lindex $argv 1]]
                ''
                ''
                  foreach t $tgts {
                    puts "Scanning target: $t"
                    set rc [catch {open_hw_target $t} open_msg]
                    if {$rc != 0} {
                      puts "Skipping target $t: $open_msg"
                      continue
                    }

                    foreach d [get_hw_devices] {
                      set part [string tolower [get_property PART $d]]
                      puts "Found device: $d  PART=$part  TARGET=$t"
                      if {[string first $needle $part] >= 0} {
                        lappend matches $d
                        lappend match_targets $t
                      }
                    }

                    catch {close_hw_target $t}
                  }
                ''
                ''
                  connect_hw_server -url localhost:3121
                ''
                ''
                  vivado -mode batch -log "$vivado_log" -journal "$vivado_jou" -source "$tcl_file" -tclargs "$image" "$part_hint" &
                ''
              ]
              [
                ''
                  ${hwServerPortShell}
                  ${hwServerLogShell}

                  umask 000

                  hw_server_port="$(helios_hw_server_port)"
                  hw_server_url="localhost:$hw_server_port"
                  program_lock_platform="''${platform//[^a-zA-Z0-9_.-]/_}"
                  program_lock_dir="''${COYOTE_NIX_PROGRAM_LOCK_DIR:-/tmp/coyote-program-cli-$program_lock_platform-$hw_server_port.lock}"
                  program_lock_acquired=0
                ''
                ''
                  cleanup_program_cli() {
                    if [ -n "$vivado_pid" ] && kill -0 "$vivado_pid" 2>/dev/null; then
                      kill "$vivado_pid" 2>/dev/null || true
                      wait "$vivado_pid" 2>/dev/null || true
                    fi

                    if [ -n "$hw_server_pid" ] && kill -0 "$hw_server_pid" 2>/dev/null; then
                      kill -- "-$hw_server_pid" 2>/dev/null || kill "$hw_server_pid" 2>/dev/null || true
                      wait "$hw_server_pid" 2>/dev/null || true
                    fi

                    if [ -n "$tcl_file" ] && [ -f "$tcl_file" ]; then
                      rm -f "$tcl_file"
                    fi

                    if [ "$program_lock_acquired" = "1" ] && [ -d "$program_lock_dir" ]; then
                      rm -rf "$program_lock_dir" 2>/dev/null || true
                    fi
                  }
                ''
                ''
                  hw_server_uses_port() {
                    local pid="$1" arg saw_s url
                    local args=()

                    if ! mapfile -d "" -t args <"/proc/$pid/cmdline" 2>/dev/null; then
                      return 0
                    fi

                    saw_s=0
                    for arg in "''${args[@]}"; do
                      if [ "$saw_s" = "1" ]; then
                        url="$arg"
                        case "$url" in
                          *":$hw_server_port"|"$hw_server_port") return 0 ;;
                          *) return 1 ;;
                        esac
                      fi

                      case "$arg" in
                        -s)
                          saw_s=1
                          ;;
                        -s*)
                          url="''${arg#-s}"
                          [ -n "$url" ] || continue
                          case "$url" in
                            *":$hw_server_port"|"$hw_server_port") return 0 ;;
                            *) return 1 ;;
                          esac
                          ;;
                      esac
                    done

                    # hw_server defaults to tcp::3121 when no -s option is present.
                    [ "$hw_server_port" = "3121" ]
                  }

                  find_foreign_hw_servers() {
                    local current_uid pid pid_uid info

                    current_uid="$(id -u)"
                    for pid in $(pgrep -x hw_server || true); do
                      hw_server_uses_port "$pid" || continue
                      pid_uid="$(ps -o uid= -p "$pid" 2>/dev/null | awk '{print $1}' || true)"
                      [ -n "$pid_uid" ] || continue

                      if [ "$pid_uid" != "$current_uid" ]; then
                        info="$(ps -o user= -o pid= -o args= -p "$pid" 2>/dev/null || true)"
                        if [ -n "$info" ]; then
                          printf '%s\n' "$info"
                        else
                          printf 'uid=%s pid=%s hw_server port=%s\n' "$pid_uid" "$pid" "$hw_server_port"
                        fi
                      fi
                    done
                  }
                ''
                ''
                  stop_own_hw_servers() {
                    local current_uid pid pid_uid remaining_pids attempts
                    local own_pids=()

                    current_uid="$(id -u)"
                    for pid in $(pgrep -x hw_server || true); do
                      hw_server_uses_port "$pid" || continue
                      pid_uid="$(ps -o uid= -p "$pid" 2>/dev/null | awk '{print $1}' || true)"
                      [ -n "$pid_uid" ] || continue

                      if [ "$pid_uid" = "$current_uid" ]; then
                        own_pids+=("$pid")
                      fi
                    done

                    if [ "''${#own_pids[@]}" -eq 0 ]; then
                      return 0
                    fi

                    echo "Stopping existing hw_server process(es) on port $hw_server_port: ''${own_pids[*]}"
                    kill "''${own_pids[@]}" 2>/dev/null || true

                    attempts=0
                    while [ "$attempts" -lt 10 ]; do
                      remaining_pids=()
                      for pid in "''${own_pids[@]}"; do
                        if kill -0 "$pid" 2>/dev/null; then
                          remaining_pids+=("$pid")
                        fi
                      done

                      if [ "''${#remaining_pids[@]}" -eq 0 ]; then
                        return 0
                      fi

                      sleep 0.2
                      attempts=$((attempts + 1))
                    done

                    echo "ERROR: hw_server process(es) on port $hw_server_port did not exit after SIGTERM: ''${remaining_pids[*]}" >&2
                    echo "Refusing to force-kill them; another programming/debug session may be active." >&2
                    echo "Stop them manually if they are stale, then retry program-cli." >&2
                    exit 1
                  }
                ''
                ''
                  fallback_hw_server_log="''${TMPDIR:-/tmp}/hw_server-$(id -u)-$hw_server_port.log"
                  hw_server_log="''${HW_SERVER_LOG:-}"
                  if [ -z "$hw_server_log" ]; then
                    if [ -n "''${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && [ -w "$XDG_RUNTIME_DIR" ]; then
                      hw_server_log="$XDG_RUNTIME_DIR/hw_server-$hw_server_port.log"
                    else
                      hw_server_log="$fallback_hw_server_log"
                    fi
                  fi
                  hw_server_log="$(helios_prepare_hw_server_log "$hw_server_log" "$fallback_hw_server_log")"

                  setsid hw_server -L- -s "tcp::$hw_server_port" >"$hw_server_log" 2>&1 &
                  hw_server_pid="$!"
                  sleep 2

                  if ! kill -0 "$hw_server_pid" 2>/dev/null; then
                    echo "ERROR: hw_server exited before programming started." >&2
                    echo "hw_server log: $hw_server_log" >&2
                    sed 's/^/  /' "$hw_server_log" >&2 || true
                    exit 1
                  fi
                ''
                ''
                  if {$argc < 4} {
                    puts "Usage: vivado -mode batch -source <tcl> -tclargs <image> <part_hint> <hw_server_url> <target_hint>"
                    exit 1
                  }
                  set image  [lindex $argv 0]
                  set needle [string tolower [lindex $argv 1]]
                  set hw_server_url [lindex $argv 2]
                  set target_needle [string tolower [lindex $argv 3]]
                ''
                ''
                  foreach t $tgts {
                    set target_lower [string tolower $t]
                    if {$target_needle ne "" && [string first $target_needle $target_lower] < 0} {
                      puts "Skipping target: $t (does not match FPGA_JTAG_TARGET=$target_needle)"
                      continue
                    }

                    puts "Scanning target: $t"
                    set rc [catch {open_hw_target $t} open_msg]
                    if {$rc != 0} {
                      puts "Skipping target $t: $open_msg"
                      continue
                    }

                    foreach d [get_hw_devices] {
                      set part [string tolower [get_property PART $d]]
                      puts "Found device: $d  PART=$part  TARGET=$t"
                      if {[string first $needle $part] >= 0} {
                        lappend matches $d
                        lappend match_targets $t
                      }
                    }

                    catch {close_hw_target $t}
                  }
                ''
                ''
                  connect_hw_server -url $hw_server_url
                ''
                ''
                  vivado -mode batch -log "$vivado_log" -journal "$vivado_jou" -source "$tcl_file" -tclargs "$image" "$part_hint" "$hw_server_url" "''${FPGA_JTAG_TARGET:-}" &
                ''
              ]
              (builtins.readFile "${coyoteNix}/nix/tools/program-cli.sh");
        };

        deployHw = pkgs.writeShellApplication {
          name = "deploy-hw";
          runtimeInputs = [
            programCli
            tools.unload-driver
            tools.hot-reset
            tools.set-hugepages
            tools.insert-driver
          ];
          text = ''
            exec ${tools.deploy-hw}/bin/deploy-hw "$@"
          '';
        };

        heliosCompileCommandsHook = ''
          ${doctor.hostFpgaEnvShellFragment}

          if [ "''${HELIOS_SKIP_AUTO_COMPILE_COMMANDS:-0}" != "1" ]; then
            helios_project_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
            helios_sw_dir="$helios_project_root/sw"

            if [ -f "$helios_sw_dir/CMakeLists.txt" ]; then
              helios_project_id="$(printf '%s' "$helios_project_root" | sha256sum | awk '{print substr($1, 1, 16)}')"
              helios_cache_home="''${XDG_CACHE_HOME:-''${HOME:-/tmp}/.cache}"
              helios_compile_root="''${HELIOS_COMPILE_COMMANDS_ROOT:-$helios_cache_home/helios-coyote/$helios_project_id}"
              helios_build_dir="$helios_compile_root/sw"
              helios_log_path="$helios_build_dir/cmake-configure.log"
              helios_preset="''${HELIOS_SW_CMAKE_PRESET:-sw-default}"

              if [ "''${EN_SIM:-0}" = "1" ]; then
                helios_preset="''${HELIOS_SW_CMAKE_PRESET:-sw-sim}"
              fi

              mkdir -p "$helios_build_dir"

              if ! cmake -S "$helios_sw_dir" --preset "$helios_preset" -B "$helios_build_dir" >"$helios_log_path" 2>&1; then
                echo "helios-coyote: CMake configure failed; see $helios_log_path" >&2
                tail -n 40 "$helios_log_path" >&2 || true
                exit 1
              fi

              if [ -f "$helios_build_dir/compile_commands.json" ]; then
                ln -sfn "$helios_build_dir/compile_commands.json" "$helios_project_root/compile_commands.json"
              fi
            fi
          fi
        '';

        mkXilinxDevShell =
          {
            board,
            fpgaPackage,
            fpgaArtifact,
            simPackageProject,
            simPackageRuntime,
            simSession,
          }:
          coyoteNix.lib.mkCoyoteDevShell {
            inherit
              pkgs
              tools
              coyoteRoot
              board
              ;
            withXilinx = true;
            fpgaPackage = fpgaPackage;
            fpgaArtifact = fpgaArtifact;
            packages = [
              (mkXdbWrapper board.simXilinxVersion)
              hwServer
              programCli
              deployHw
            ];
            sim = {
              workspaceSuffix = board.board;
              packageProject = simPackageProject;
              packageRuntime = simPackageRuntime;
              projectName = "helios-coyote.xpr";
              simset = "sim_1";
              top = "tb_user";
              mode = "behavioral";
              session = simSession;
            };
            shellHook = heliosCompileCommandsHook;
          };
      in
      {
        devShells = {
          default = coyoteNix.lib.mkCoyoteDevShell {
            inherit pkgs tools coyoteRoot;
            packages = [
              tools.checkXilinxEnv
              programCli
              deployHw
              tools.unload-driver
              tools.hot-reset
              tools.insert-driver
              tools.set-hugepages
              tools.gen-verible-filelist
            ];
            shellHook = heliosCompileCommandsHook;
          };
        }
        // lib.optionalAttrs isX86_64 {
          ultrascale = mkXilinxDevShell {
            board = doctor.boards.u280;
            fpgaPackage = "helios-u280";
            fpgaArtifact = "cyt_top.bit";
            simPackageProject = packagePath "helios-u280-sim" "project/sim/helios-coyote.xpr";
            simPackageRuntime = packagePath "helios-u280-sim" "project/sim";
            simSession = "ultrascale";
          };

          versal = mkXilinxDevShell {
            board = doctor.boards.v80;
            fpgaPackage = "helios-v80";
            fpgaArtifact = "cyt_top.pdi";
            simPackageProject = packagePath "helios-v80-sim" "project/sim/helios-coyote.xpr";
            simPackageRuntime = packagePath "helios-v80-sim" "project/sim";
            simSession = "versal";
          };

          xilinx = mkXilinxDevShell {
            board = doctor.boards.u280;
            fpgaPackage = "helios-u280";
            fpgaArtifact = "cyt_top.bit";
            simPackageProject = packagePath "helios-u280-sim" "project/sim/helios-coyote.xpr";
            simPackageRuntime = packagePath "helios-u280-sim" "project/sim";
            simSession = "ultrascale";
          };
        };

        packages = {
          helios-host = heliosHost;
          pycoyote = pycoyotePackage;
          vivado = tools.vivado;
          hw_server = hwServer;
          vitis_hls = tools.vitis_hls;
        }
        // heliosHwPackages
        // coyoteDriverPackages;

        apps = {
          program-cli = mkApp programCli "program-cli";
          deploy-hw = mkApp deployHw "deploy-hw";
          unload-driver = mkApp tools.unload-driver "unload-driver";
          hot-reset = mkApp tools.hot-reset "hot-reset";
          insert-driver = mkApp tools.insert-driver "insert-driver";
          set-hugepages = mkApp tools.set-hugepages "set-hugepages";
          vivado = mkApp tools.vivado "vivado";
          hw_server = mkApp hwServer "hw_server";
          vitis_hls = mkApp tools.vitis_hls "vitis_hls";
          helios-host = mkApp heliosHost "helios-host";
        };

        checks.shellcheck = pkgs.runCommand "shellcheck" { nativeBuildInputs = [ pkgs.shellcheck ]; } ''
          cd ${./.}
          shellcheck -s bash scripts/*.sh
          touch $out
        '';

        checks.sw-protocol-test = heliosHost.overrideAttrs (old: {
          pname = "sw-protocol-test";
          doCheck = true;
          checkPhase = (old.checkPhase or "") + ''
            runHook preCheck
            ctest --output-on-failure -R helios-protocol-test
            runHook postCheck
          '';
        });

        formatter = pkgs.nixfmt-rfc-style;
      }
    );

  nixConfig = {
    extra-sandbox-paths = "/share/xilinx";
  };
}
