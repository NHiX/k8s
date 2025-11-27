#!/usr/bin/env perl
# -------------------------------------------------------------
# HC Manager (formerly ExploitManager)
# Perl script to control Cloverleaf site (start/stop/status/menu/cleanup)
# Auteur: [NLt/EquipeHealth-comm]
# Date: [20250428/last modification]
# Version: [1.3.2] - Full i18n support.
# -------------------------------------------------------------

use strict;
use warnings;
use Time::HiRes qw(sleep time);
use IPC::Open3;
use Symbol;
use POSIX qw(strftime);
use FindBin;
use File::Spec;
use File::Copy qw(copy);
use File::Glob qw(:bsd_glob);
use File::Basename;
use JSON::PP;

# Ensure proper encoding for output
binmode(STDOUT, ":utf8");
binmode(STDERR, ":utf8");

# --- i18n ---
my $LANG = 'fr'; # Default fallback

# Detect language from OS environment variables
foreach my $var (qw(LC_ALL LC_MESSAGES LANG)) {
    if (defined $ENV{$var} && $ENV{$var} =~ /^([a-z]{2})/i) {
        my $detected = lc($1);
        # Check if language is supported (fr, en, de)
        if ($detected eq 'fr' || $detected eq 'en' || $detected eq 'de') {
            $LANG = $detected;
            last;
        }
    }
}

my %MESSAGES;

sub load_language {
    my $lang = shift;
    # Check PAR_TEMP first for packed resources, then FindBin::Bin
    my $script_dir = $ENV{PAR_TEMP} ? File::Spec->catdir($ENV{PAR_TEMP}, 'inc') : $FindBin::Bin;

    # Sometimes PAR packs directly under inc, sometimes structure is preserved.
    # Logic: if lang/ exists under script_dir, use it. If not, fallback to FindBin::Bin.
    unless (-d File::Spec->catdir($script_dir, 'lang')) {
         $script_dir = $FindBin::Bin;
    }

    my $lang_file = File::Spec->catfile($script_dir, 'lang', "$lang.json");

    unless (-e $lang_file) {
        # Silent fallback or warn if verbose
        $lang_file = File::Spec->catfile($script_dir, 'lang', "fr.json");
    }

    if (open my $fh, '<', $lang_file) {
        local $/;
        my $json_text = <$fh>;
        close $fh;
        eval {
            %MESSAGES = %{ decode_json($json_text) };
        };
        if ($@) {
            die "Error parsing language file '$lang_file': $@";
        }
    } else {
        warn "Could not open language file '$lang_file': $!. Using raw keys.\n";
    }
}

sub msg {
    my ($key, @args) = @_;
    my $format = $MESSAGES{$key};
    unless (defined $format) {
        return "[$key]";
    }
    if (@args) {
        return sprintf($format, @args);
    }
    return $format;
}

sub is_confirmed {
    my $input = shift;
    return 0 unless defined $input;
    $input =~ s/^\s+|\s+$//g; # trim
    return 0 if $input eq '';

    my $yes_prefix = msg('yes_prefix') || 'oui';

    return 1 if (lc($input) eq 'y' || lc($input) eq 'o');
    return 1 if (lc($input) eq lc($yes_prefix));
    return 1 if (length($input) >= length($yes_prefix) && lc(substr($input, 0, length($yes_prefix))) eq lc($yes_prefix));

    return 0;
}

load_language($LANG);

# --- Constants ---
my $MARKER_FILENAME = 'hc-manager.ok'; # Renamed from exploitmanager.ok

# --- OS specific variables ---
my $IS_WINDOWS = ($^O eq 'MSWin32');
my $HAS_WIN32_CONSOLE = 0;
my ($CONSOLE, $normal_attr, $red_attr);

# --- Initial check ---
if ($IS_WINDOWS) {
    # --- Windows dependencies check ---
    my $script_dir = $FindBin::Bin;
    my $marker_file = File::Spec->catfile($script_dir, $MARKER_FILENAME);

    if (-e $marker_file) {
        # Already done
    } else {
        print msg('win_init_check') . "\n";
        my @required_dlls = ('advapi32.dll', 'psapi.dll', 'KERNEL32.dll');
        my $system_root = $ENV{SystemRoot} || 'C:\Windows';
        my $system32_dir = File::Spec->catdir($system_root, 'System32');
        my $missing_dlls = 0;
        my %dll_status;

        foreach my $dll (@required_dlls) {
            my $dll_path = File::Spec->catfile($script_dir, $dll);
            $dll_status{$dll} = (-e $dll_path) ? "present" : "manquant";
            $missing_dlls = 1 if $dll_status{$dll} eq "manquant";
        }

        if (!$missing_dlls) {
            print msg('win_dlls_present', $script_dir) . "\n";
            if (open(my $fh_marker, '>', $marker_file)) {
                 print $fh_marker strftime("Verification OK le %Y-%m-%d %H:%M:%S\n", localtime);
                 close $fh_marker;
                 print msg('win_marker_created', $MARKER_FILENAME) . "\n";
            } else {
                 print STDERR msg('win_marker_error', $marker_file, $!) . "\n";
            }
        } else {
            print msg('win_dlls_missing', $script_dir) . "\n";
            foreach my $dll (@required_dlls) { printf "  - %-15s : %s\n", $dll, $dll_status{$dll}; }
            print msg('win_copy_attempt', $system32_dir);
            my $copy_errors = 0;
            foreach my $dll (@required_dlls) {
                if ($dll_status{$dll} eq "manquant") {
                    my $source_dll = File::Spec->catfile($system32_dir, $dll);
                    my $dest_dll = File::Spec->catfile($script_dir, $dll);
                    if (-e $source_dll) {
                        print "  Copie de '$source_dll' vers '$script_dir'...";
                        if (copy($source_dll, $dest_dll)) { print msg('win_copy_ok') . "\n"; }
                        else { print msg('win_copy_fail', $!) . "\n"; $copy_errors = 1; }
                    } else { print msg('win_copy_source_not_found', $source_dll) . "\n"; $copy_errors = 1; }
                }
            }
            if ($copy_errors) { print STDERR msg('win_copy_critical_error', $system32_dir) . "\n"; exit 1; }

            print msg('win_hciss_restart_attempt') . "\n";
            print msg('win_hciss_stop'); my $stop_hciss_code = system('hciss -k h'); my $stop_exit_value = $? >> 8;
            if ($stop_hciss_code == 0 || $stop_exit_value == 2) { print msg('win_copy_ok') . ($stop_exit_value == 2 ? " (Service deja arrete? Code: $stop_exit_value)\n" : "\n"); }
            else { print msg('win_copy_fail', $stop_exit_value) . "\n"; print STDERR msg('win_hciss_stop_fail') . "\n"; exit 1; }
            sleep 2;
            print msg('win_hciss_start'); my $start_hciss_code = system('hciss -s h'); my $start_exit_value = $? >> 8;
            if ($start_hciss_code == 0) { print msg('win_copy_ok') . "\n"; }
            else { print msg('win_copy_fail', $start_exit_value) . "\n"; print STDERR msg('win_hciss_start_fail') . "\n"; exit 1; }

            print msg('win_deps_success') . "\n";
            if (open(my $fh_marker, '>', $marker_file)) { print $fh_marker strftime("Setup OK le %Y-%m-%d %H:%M:%S\n", localtime); close $fh_marker; print msg('win_marker_created', $MARKER_FILENAME) . "\n"; }
            else { print STDERR msg('win_marker_error', $marker_file, $!) . "\n"; }
        }
        print msg('win_end_check') . "\n\n";
    }

    # --- Initialisation Couleurs Windows ---
    eval {
        require Win32::Console;
        $CONSOLE = Win32::Console->new( Win32::Console::STD_OUTPUT_HANDLE() );
        if ($CONSOLE) {
            $HAS_WIN32_CONSOLE = 1;
            $normal_attr = $CONSOLE->Attr();
            my $FG_BRIGHT_RED = 0x000C;
            $red_attr = ($normal_attr & 0xFFF0) | $FG_BRIGHT_RED;
        }
    };
    if ($@ || !$HAS_WIN32_CONSOLE) {
        $HAS_WIN32_CONSOLE = 0;
        print STDERR msg('win_console_warning') . "\n";
    }
}
# --- Fin section specifique Windows ---


# --- Configuration des commandes Cloverleaf ---
my $status_command      = 'hciprocstatus';
my $start_command       = 'hcisitectl -S';
my $site_stop_command   = 'hcisitectl -f -K';
my $site_verify_command = 'hcisitectl -v';
my $process_run_command_base = 'hcienginerun -p';
my $process_stop_command_base= 'hcienginestop -p';
my $showroot_command    = 'showroot';
my $conn_status_command = 'hciconnstatus';
my $lmclear_command_base= 'hcilmclear -p';
my $cleanup_command     = 'hcisitecleanup';
my $dbdump_recovery_count_command = 'hcidbdump -r -C';
my $dbdump_error_count_command    = 'hcidbdump -e -C';
my $keybuild_rlog_command         = 'keybuild rlog';
my $dchain_rlog_command           = 'dchain rlog';
my $dbinit_icl_command            = 'hcidbinit -iC';
# --- Fin Configuration ---

# --- Configuration de l'arret/demarrage sequentiel ---
my $DAEMON_INIT_DELAY   = 5;
my $STOP_CHECK_INTERVAL = 5;
my $STOP_TIMEOUT        = 180;
my $MONITOR_START_DELAY = 10;
# --- Fin Configuration ---


# --- Definition de l'action ---
my $action = '';
my $arg = defined($ARGV[0]) ? ($ARGV[0] eq '--help' ? $ARGV[0] : lc($ARGV[0])) : '';
if ( $arg eq 'start' ) { $action = 'start'; }
elsif ( $arg eq 'stop' ) { $action = 'stop'; }
elsif ( $arg eq 'status' ) { $action = 'status'; }
elsif ( $arg eq 'menu' || $arg eq '' ) { $action = 'menu'; }
elsif ( $arg eq '-h' || $arg eq 'aide' || $arg eq 'help' || $arg eq '--help' ) { $action = 'usage'; }
else { print STDERR msg('invalid_argument', $ARGV[0]) . "\n"; $action = 'usage'; }
# --- Fin Definition de l'action ---

# --- Execution de l'action ---
my $final_exit_code = 1;
if ($action eq 'usage' && $arg ne '' && $arg ne '-h' && $arg ne 'aide' && $arg ne 'help' && $arg ne '--help') { print_usage(); exit 1; }
if ($action eq 'start') { $final_exit_code = do_start(); }
elsif ($action eq 'stop') { $final_exit_code = do_stop(); }
elsif ($action eq 'status') { $final_exit_code = display_status_summary(); }
elsif ($action eq 'menu') { $final_exit_code = display_interactive_menu(); }
elsif ($action eq 'usage') { print_usage(); $final_exit_code = 0; }
exit $final_exit_code;
# --- Fin Execution ---


# ==========================================================
# --- Sous-routines d'Action ---
# ==========================================================

# --- Logique de demarrage ---
sub do_start {
    my $start_time = time();
    my $start_time_str = strftime "%H:%M:%S %Y-%m-%d", localtime($start_time);
    print msg('start_seq', $start_time_str) . "\n";
    my $process_start_errors = 0;
    my $exit_code = 1;
    my $exit_code_daemons = execute_cloverleaf_command($start_command, msg('daemon_start_desc', $start_command), 1);
    if ($exit_code_daemons != 0) {
        print msg('daemon_start_fail', $start_command) . "\n";
        my $end_time = time(); my $end_time_str = strftime "%H:%M:%S %Y-%m-%d", localtime($end_time); my $duration = int($end_time - $start_time + 0.5);
        print msg('op_start_end_fail') . "\n";
        print msg('duration_stats', $start_time_str, $end_time_str, $duration) . "\n";
        return $exit_code_daemons;
    } else { print msg('daemon_start_success') . "\n"; }
    if ($DAEMON_INIT_DELAY > 0) { print msg('pause_daemon_init', $DAEMON_INIT_DELAY) . "\n"; sleep $DAEMON_INIT_DELAY; }
    print "\n" . msg('proc_start_identify') . "\n";
    my $output_status_final = `$status_command 2>&1`; my $exit_code_status_final = $? >> 8; my @processes_to_start;
    if ($exit_code_status_final == 0) {
        my $in_data = 0;
        for my $line (split /\R/, $output_status_final) {
            if ($line =~ /^-{3,}\s+-{3,}/) { $in_data = 1; next; } next unless $in_data;
            if ($line =~ /^\s*(\S+)\s+(\S+)/) { my ($proc, $state) = ($1, $2); if (defined $state && lc($state) ne 'up' && lc($proc) ne 'hcimonitord' && lc($proc) ne 'lockmgr') { push @processes_to_start, $proc; } }
        }
    } else { print msg('proc_status_fail_msg', $exit_code_status_final) . "\n"; my $hint = ($exit_code_status_final == 69) ? msg('proc_status_fail_hint_monitor_inactive') : ""; print msg('proc_start_cancel', $hint) . "\n"; $process_start_errors = 1; @processes_to_start = (); }
    if (@processes_to_start) {
        print msg('proc_start_list', join(", ", @processes_to_start)) . "\n"; print msg('proc_send_start_cmd', $process_run_command_base) . "\n";
        for my $proc_name (@processes_to_start) {
            my $run_cmd = "$process_run_command_base $proc_name"; my $run_exit_code = execute_cloverleaf_command($run_cmd, msg('desc_start_proc', $proc_name), 0, 1);
            if ($run_exit_code == 0) { my $timestamp = strftime "%H:%M:%S %Y-%m-%d", localtime; print msg('proc_start_cmd_sent', $proc_name, $timestamp) . "\n"; }
            else { print msg('proc_start_cmd_fail', $proc_name, $run_exit_code) . "\n"; $process_start_errors = 1; }
        }
    } elsif ($exit_code_status_final == 0) { print msg('proc_start_none') . "\n"; }
    my $end_time = time(); my $end_time_str = strftime "%H:%M:%S %Y-%m-%d", localtime($end_time); my $duration = int($end_time - $start_time + 0.5);
    if ($exit_code_daemons == 0 && !$process_start_errors) { print msg('op_start_end_success') . "\n"; $exit_code = 0; }
    else { print msg('op_start_end_fail') . "\n"; $exit_code = 1; }
    print msg('duration_stats', $start_time_str, $end_time_str, $duration) . "\n";
    return $exit_code;
}

# --- Logique d'arret ---
sub do_stop {
    my $start_time = time(); my $start_time_str = strftime "%H:%M:%S %Y-%m-%d", localtime($start_time);
    print msg('stop_seq', $start_time_str) . "\n";
    my $stop_timeout = $STOP_TIMEOUT; my $all_processes_stopped_ok = 0; my $exit_code = 1; my $process_stop_errors = 0;
    print msg('proc_stop_identify', $status_command) . "\n"; my $initial_status_output = `$status_command 2>&1`; my $initial_status_exit_code = $? >> 8; my @processes_to_stop; my $attempted_monitor_start = 0;
    if ($initial_status_exit_code != 0) {
        print msg('proc_status_fail', $status_command, $initial_status_exit_code) . "\n"; print msg('verify_lockmgr', $site_verify_command) . "\n"; my $verify_exit_code = execute_cloverleaf_command($site_verify_command, msg('verify_hcimonitord'), 1, 0);
        if ($initial_status_exit_code == 69) {
            print msg('start_daemons_for_stop', $start_command) . "\n"; my $start_daemon_code = execute_cloverleaf_command($start_command, msg('start_daemons_cmd_desc'), 1, 1); $attempted_monitor_start = 1;
            if ($start_daemon_code == 0) { print msg('start_daemons_wait', $MONITOR_START_DELAY) . "\n"; sleep $MONITOR_START_DELAY; print msg('start_daemons_reidentify') . "\n"; $initial_status_output = `$status_command 2>&1`; $initial_status_exit_code = $? >> 8; }
            else { print msg('start_daemons_fail', $start_daemon_code) . "\n"; $initial_status_exit_code = 69; }
        } else { print msg('proc_status_unexpected_error', $initial_status_exit_code) . "\n"; }
    }
    if ($initial_status_exit_code == 0) {
        my $in_data = 0;
        for my $line (split /\R/, $initial_status_output) {
            if ($line =~ /^-{3,}\s+-{3,}/) { $in_data = 1; next; } next unless $in_data;
            if ($line =~ /^\s*(\S+)\s+(\S+)/) { my ($proc, $state) = ($1, $2); if (defined $state && lc($state) ne 'dead' && lc($proc) ne 'hcimonitord' && lc($proc) ne 'lockmgr') { push @processes_to_stop, $proc; } }
        }
    } else { print msg('proc_status_fail_final', $initial_status_exit_code) . "\n"; my $hint = ($initial_status_exit_code == 69 && $attempted_monitor_start) ? msg('proc_status_fail_hint_monitor_still_inactive') : ($initial_status_exit_code == 69) ? msg('proc_status_fail_hint_monitor_inactive') : ""; print msg('proc_status_cancel', $hint) . "\n"; @processes_to_stop = (); }
    if (@processes_to_stop) {
        print msg('proc_target_stop_list', join(", ", @processes_to_stop)) . "\n"; print msg('proc_send_stop_cmd', $process_stop_command_base) . "\n"; my %stop_command_failed;
        for my $proc_name (@processes_to_stop) {
            my $stop_cmd = "$process_stop_command_base $proc_name"; my $stop_exit_code = execute_cloverleaf_command($stop_cmd, msg('desc_stop_proc', $proc_name), 0, 1);
            if ($stop_exit_code == 0) { my $timestamp = strftime "%H:%M:%S %Y-%m-%d", localtime; print msg('proc_stop_cmd_sent', $proc_name, $timestamp) . "\n"; }
            else { print msg('proc_stop_cmd_fail', $proc_name, $stop_exit_code) . "\n"; $process_stop_errors = 1; }
        }
        if ($process_stop_errors) { print msg('proc_stop_any_fail') . "\n"; }
        print msg('proc_stop_wait', $stop_timeout) . "\n"; my $wait_start_time = time(); my @still_running = @processes_to_stop;
        while ( (time() - $wait_start_time) < $stop_timeout ) {
            sleep $STOP_CHECK_INTERVAL; my $current_status_output = `$status_command 2>&1`; my $current_status_exit_code = $? >> 8; my %current_states;
            if ($current_status_exit_code == 0) {
                my $in_data = 0;
                for my $line (split /\R/, $current_status_output) { if ($line =~ /^-{3,}\s+-{3,}/) { $in_data = 1; next; } next unless $in_data; if ($line =~ /^\s*(\S+)\s+(\S+)/) { $current_states{$1} = lc($2); } }
                my @check_running; for my $proc_name (@still_running) { if (!exists $current_states{$proc_name} || $current_states{$proc_name} eq 'dead') {} else { push @check_running, $proc_name; } } @still_running = @check_running;
                if (!@still_running) { print msg('proc_stop_confirmed') . "\n"; $all_processes_stopped_ok = 1; last; } else { print msg('proc_stop_waiting', join(", ", @still_running)) . "\n"; }
            } elsif ($current_status_exit_code == 69) { print msg('proc_monitor_stopped') . "\n"; $all_processes_stopped_ok = 1; last; }
            else { print msg('proc_verify_error', $current_status_exit_code) . "\n"; }
            my $elapsed_time = time() - $wait_start_time; my $remaining_time = $stop_timeout - $elapsed_time;
            if ($remaining_time <= 0 && @still_running) { print msg('proc_stop_fail_timeout', $stop_timeout) . "\n"; last; }
        }
        if (!$all_processes_stopped_ok) { print msg('proc_stop_fail_confirm') . "\n"; if (@still_running) { print msg('proc_stop_still_active', join(", ", @still_running)) . "\n"; } print msg('proc_stop_daemons_anyway') . "\n"; }
    } else { print msg('proc_stop_none') . "\n"; $all_processes_stopped_ok = 1; }
    print "\n" . msg('verify_final_monitor', $site_verify_command) . "\n"; execute_cloverleaf_command($site_verify_command, msg('desc_verify_monitor_final'), 1, 0);
    print msg('attempt_force_stop', $site_stop_command) . "\n"; my $stop_daemon_exit_code = execute_cloverleaf_command($site_stop_command, msg('desc_stop_daemons_force'), 1, 1);
    my $end_time = time(); my $end_time_str = strftime "%H:%M:%S %Y-%m-%d", localtime($end_time); my $duration = int($end_time - $start_time + 0.5);
    if ($stop_daemon_exit_code == 0 || $stop_daemon_exit_code == 1) {
        if ($all_processes_stopped_ok && !$process_stop_errors) { print msg('op_stop_end_success') . "\n"; $exit_code = 0; }
        else { print msg('op_stop_end_partial') . "\n"; print "ATTENTION: L'arret des daemons est considere comme reussi (code $stop_daemon_exit_code), mais "; if (!$all_processes_stopped_ok) { print "l'arret des processus a echoue ou expire"; print " et " if $process_stop_errors; } if ($process_stop_errors) { print "des commandes d'arret de processus ont echoue"; } print ".\n"; $exit_code = 1; }
    } else { print msg('op_stop_end_fail') . "\n"; print msg('daemon_stop_force_fail', $site_stop_command, $stop_daemon_exit_code) . "\n"; print msg('daemon_stop_force_check') . "\n"; $exit_code = $stop_daemon_exit_code; }
    print msg('duration_stats', $start_time_str, $end_time_str, $duration) . "\n";
    return $exit_code;
}


# --- Recuperer la liste des processus pour le menu ---
sub get_process_list_for_menu {
    my $output_status = `$status_command 2>&1`; my $exit_code_status = $? >> 8; my @processes;
    if ($exit_code_status == 0) { my $in_data = 0; for my $line (split /\R/, $output_status) { if ($line =~ /^-{3,}\s+-{3,}/) { $in_data = 1; next; } next unless $in_data; if ($line =~ /^\s*(\S+)/) { my $proc_name = $1; push @processes, $proc_name; } } return \@processes; }
    else { print msg('cant_get_process_list') . "\n"; my $hint = ($exit_code_status == 69) ? msg('proc_status_fail_hint_monitor_inactive') : ""; print "        $hint\n"; return undef; }
}

# --- Verifier si le site est arrete ---
sub is_site_stopped {
    my $output = `$status_command 2>&1`; my $exit_code = $? >> 8; my $is_stopped = 1;
    if ($exit_code == 0) { my $in_data = 0; for my $line (split /\R/, $output) { if ($line =~ /^-{3,}\s+-{3,}/) { $in_data = 1; next; } next unless $in_data; if ($line =~ /^\s*(\S+)\s+(\S+)/) { $is_stopped = 0; last; } } }
    return $is_stopped;
}

# --- Verifier si lockmgr est UP via hcisitectl -v ---
# Renvoie 1 si lockmgr est UP, 0 sinon (ou en cas d'erreur)
sub check_lockmgr_status {
    print msg('verify_lockmgr', $site_verify_command) . "\n";
    # Utiliser execute_cloverleaf_command pour capturer la sortie et le code retour proprement
    # On supprime la sortie en cas de succes ou d'echec pour ne pas polluer l'ecran
    my $output = "";
    my $exit_code = 1;
    eval {
        $output = `$site_verify_command 2>&1`;
        $exit_code = $? >> 8;
    };
    if ($@) {
        print msg('internal_perl_error', $site_verify_command) . "\n";
        return 0;
    }

    if ($exit_code != 0) {
        print msg('lockmgr_inactive', $site_verify_command) . "\n";
        # Afficher la sortie d'erreur si disponible
        if (length($output) > 0) {
             print msg('verify_output_header', $site_verify_command) . "\n$output\n";
        }
        return 0; # Consider lockmgr down if command fails
    }

    my $lockmgr_running = 0;
    for my $line (split /\R/, $output) {
        # Recherche la ligne exacte indiquant que lockmgr est actif
        if ($line =~ /^Lockmgr\s+is\s+running\s+on\s+pid\s+\d+/i) {
            $lockmgr_running = 1;
            last; # Trouve, on peut arreter
        }
    }

    if ($lockmgr_running) {
        print msg('lockmgr_active') . "\n";
        return 1;
    } else {
        print msg('lockmgr_inactive', $site_verify_command) . "\n";
        # Afficher la sortie pour le debug au cas ou le pattern ne correspondrait pas
        print msg('verify_output', $site_verify_command) . "\n$output\n" if length($output) > 0;
        return 0;
    }
}

# --- Demander a l'utilisateur s'il veut arreter le site ---
sub prompt_and_stop_site_if_needed {
    my ($operation_name) = @_; print msg('op_requires_stop', $operation_name) . "\n"; print msg('verify_site_state') . "\n";
    if (!is_site_stopped()) {
        print msg('site_seems_started') . "\n"; print msg('confirm_stop_site'); my $confirm_stop = <STDIN>;
        if (is_confirmed($confirm_stop)) {
            print "\n" . msg('stop_site') . "\n"; my $stop_exit_code = do_stop();
            if ($stop_exit_code == 0) { print msg('site_stopped_success') . "\n"; return 1; }
            else { print msg('site_stop_fail', $stop_exit_code) . "\n"; print msg('op_cancelled_named', $operation_name) . "\n"; return 0; }
        } else { print msg('op_cancelled_site_not_stopped', $operation_name) . "\n"; return 0; }
    } else { print msg('site_already_stopped') . "\n"; return 1; }
}


# --- Affichage du sous-menu pour les operations DB ---
sub display_db_operations_submenu {
    while (1) {
        print "\n" . msg('db_ops_header') . "\n";
        print msg('db_menu_1') . "\n";
        print msg('db_menu_2') . "\n";
        print msg('db_menu_3') . "\n";
        print msg('db_menu_4') . "\n";
        print msg('db_menu_5') . "\n";
        print msg('db_menu_6') . "\n";
        print "----------------------------------\n"; print msg('your_choice');
        my $choice = <STDIN>; if (!defined $choice) { print msg('input_not_detected') . "\n"; last; } chomp $choice;

        if ($choice eq '1') {
            print msg('launch_dbdump_rec', $dbdump_recovery_count_command) . "\n";
            my $can_run_dbdump = 1;
            # --- DEBUT VERIF LOCKMGR LINUX ---
            if (!$IS_WINDOWS) {
                unless (check_lockmgr_status()) {
                    print msg('error_lockmgr_linux') . "\n";
                    $can_run_dbdump = 0;
                }
            }
            # --- FIN VERIF LOCKMGR LINUX ---
            if ($can_run_dbdump) {
                my $cmd_exit_code = execute_cloverleaf_command($dbdump_recovery_count_command, msg('desc_db_recovery'), 1, 0);
                print "\n" . msg('op_finished', $cmd_exit_code) . "\n";
            } else {
                print "\n" . msg('op_cancelled') . "\n";
            }
            print msg('press_enter');
            <STDIN>;
        } elsif ($choice eq '2') {
            print msg('launch_dbdump_err', $dbdump_error_count_command) . "\n";
            my $can_run_dbdump = 1;
            # --- DEBUT VERIF LOCKMGR LINUX ---
            if (!$IS_WINDOWS) {
                unless (check_lockmgr_status()) {
                    print msg('error_lockmgr_linux') . "\n";
                    $can_run_dbdump = 0;
                }
            }
             # --- FIN VERIF LOCKMGR LINUX ---
            if ($can_run_dbdump) {
                my $cmd_exit_code = execute_cloverleaf_command($dbdump_error_count_command, msg('desc_db_error'), 1, 0);
                print "\n" . msg('op_finished', $cmd_exit_code) . "\n";
            } else {
                print "\n" . msg('op_cancelled') . "\n";
            }
            print msg('press_enter');
            <STDIN>;
        } elsif ($choice eq '3') {
            print msg('rebuild_index_header') . "\n";
            if (prompt_and_stop_site_if_needed("keybuild rlog")) {
                print msg('confirm_rebuild', $keybuild_rlog_command);
                my $confirm_run = <STDIN>;
                if (is_confirmed($confirm_run)) {
                    print msg('launch_rebuild', $keybuild_rlog_command) . "\n";
                    my $cmd_exit_code = execute_cloverleaf_command($keybuild_rlog_command, msg('desc_keybuild'), 1, 0);
                    print "\n" . msg('op_finished', $cmd_exit_code) . "\n";
                } else { print msg('cancel_rebuild') . "\n"; }
            }
            print msg('press_enter'); <STDIN>;
        }
        elsif ($choice eq '4') {
            print msg('defrag_header') . "\n";
            print msg('defrag_warning') . "\n";
            if (prompt_and_stop_site_if_needed("dchain rlog")) {
                print msg('confirm_defrag', $dchain_rlog_command);
                my $confirm_run = <STDIN>;
                if (is_confirmed($confirm_run)) {
                    print msg('launch_defrag', $dchain_rlog_command) . "\n";
                    my $cmd_exit_code = execute_cloverleaf_command($dchain_rlog_command, msg('desc_dchain'), 1, 0);
                    print "\n" . msg('op_finished', $cmd_exit_code) . "\n";
                } else { print msg('cancel_defrag') . "\n"; }
            }
            print msg('press_enter'); <STDIN>;
        }
        elsif ($choice eq '5') {
            print msg('reset_icl_header') . "\n";
            print msg('reset_icl_warning') . "\n";
            if (prompt_and_stop_site_if_needed("hcidbinit -iC")) {
                print msg('confirm_reset_icl', $dbinit_icl_command);
                my $confirm_reset = <STDIN>;
                if (is_confirmed($confirm_reset)) {
                    print msg('launch_reset_icl', $dbinit_icl_command) . "\n";
                    my $cmd_exit_code = execute_cloverleaf_command($dbinit_icl_command, msg('desc_dbinit'), 1, 0, "y\n");
                    print "\n" . msg('op_finished', $cmd_exit_code) . "\n";
                } else { print msg('cancel_reset_icl') . "\n"; }
            }
            print msg('press_enter'); <STDIN>;
        }
        elsif ($choice eq '6') { last; }
        else { print "\n" . msg('choice_invalid', $choice) . "\n"; print msg('press_enter'); <STDIN>; }
    }
}


# --- Affichage du menu interactif ---
sub display_interactive_menu {
    my $site_name_for_display = get_hci_site_name(1); my $hci_root = "N/A"; my $hci_site_path = "N/A"; my $rlog_size_str = "N/A"; my $elog_size_str = "N/A"; my $showroot_ok = 0; my $output_showroot = `$showroot_command 2>&1`; my $exit_code_showroot = $? >> 8;
    if ($exit_code_showroot == 0) { if ($output_showroot =~ /HCI root is\s+(.*)/) { $hci_root = $1; $hci_root =~ s/\s+$//; } if ($output_showroot =~ /HCI site is\s+(.*)/) { $hci_site_path = $1; $hci_site_path =~ s/\s+$//; $showroot_ok = 1 if ($hci_root ne "N/A" && $hci_site_path ne "N/A"); } }
    if ($showroot_ok) { my $db_dir = File::Spec->catdir($hci_root, $hci_site_path, 'exec', 'databases'); my ($rlog_bytes, $rlog_err) = get_dir_size($db_dir, 'rlog*'); $rlog_size_str = defined $rlog_err ? "Erreur" : format_bytes($rlog_bytes); my ($elog_bytes, $elog_err) = get_dir_size($db_dir, 'elog*'); $elog_size_str = defined $elog_err ? "Erreur" : format_bytes($elog_bytes); }
    my $menu_exit_code = 0;
    while (1) {
        print "\n" . msg('menu_header') . "\n"; print STDERR "\n";
        print msg('site_cloverleaf', $site_name_for_display) . "\n";
        print msg('recovery_size', $rlog_size_str) . "\n";
        print msg('error_size', $elog_size_str) . "\n";
        print msg('separator_short') . "\n";
        print msg('menu_1', $site_name_for_display) . "\n";
        print msg('menu_2', $site_name_for_display) . "\n";
        print msg('menu_3', $site_name_for_display) . "\n";
        print msg('menu_4') . "\n";
        print msg('menu_5') . "\n";
        print msg('menu_6') . "\n";
        print msg('menu_7') . "\n";
        print msg('separator_short') . "\n";
        print msg('your_choice');
        my $choice = <STDIN>; if (!defined $choice) { print msg('input_not_detected_exit') . "\n"; $menu_exit_code = 1; last; } chomp $choice;
        if ($choice eq '1') { print "\n" . msg('stop_site') . "\n"; $menu_exit_code = do_stop(); print msg('press_enter'); <STDIN>; }
        elsif ($choice eq '2') { print "\n" . msg('start_site') . "\n"; $menu_exit_code = do_start(); print msg('press_enter'); <STDIN>; }
        elsif ($choice eq '3') { print "\n" . msg('status_site') . "\n"; $menu_exit_code = display_status_summary(); print "\n" . msg('status_displayed', $menu_exit_code) . " " . msg('press_enter'); <STDIN>; }
        elsif ($choice eq '4') { display_db_operations_submenu(); }
        elsif ($choice eq '5') {
            print "\n" . msg('process_unlock_menu') . "\n"; my $process_list_ref = get_process_list_for_menu();
            if (defined $process_list_ref) {
                my @process_list = @{$process_list_ref};
                if (@process_list) {
                    print msg('process_unlock_list') . "\n";
                    for my $i (0 .. $#process_list) { printf "%d - %s\n", $i + 1, $process_list[$i]; }
                    print "\n" . msg('process_unlock_prompt');
                    my $user_input = <STDIN>;
                    if (!defined $user_input) { print msg('input_not_detected_menu') . "\n"; }
                    else {
                        chomp $user_input; my $proc_to_clear = undef;
                        if ($user_input =~ /^\d+$/) {
                            my $index = $user_input - 1;
                            if ($index >= 0 && $index <= $#process_list) {
                                $proc_to_clear = $process_list[$index]; print msg('select_by_number', $proc_to_clear) . "\n";
                            } else { print msg('process_unlock_not_found', $user_input) . "\n"; }
                        } elsif ($user_input =~ /\S/) {
                            my $found = 0;
                            foreach my $p_name (@process_list) {
                                if (lc($p_name) eq lc($user_input)) { $proc_to_clear = $p_name; $found = 1; print msg('select_by_name', $proc_to_clear) . "\n"; last; }
                            }
                            if (!$found) {
                                # Strict validation for process name to prevent injection
                                if ($user_input =~ /^[a-zA-Z0-9_.-]+$/) {
                                    $proc_to_clear = $user_input;
                                    print msg('process_unlock_auto', $proc_to_clear) . "\n";
                                } else {
                                    print "ERREUR: Nom de processus invalide (caracteres autorises: a-z, 0-9, _, ., -). Operation annulee.\n";
                                }
                            }
                        } else { print msg('process_unlock_empty') . "\n"; }
                        if (defined $proc_to_clear) {
                            my $clear_cmd = "$lmclear_command_base $proc_to_clear";
                            print msg('unlock_attempt', $proc_to_clear) . "\n";
                            my $clear_exit_code = execute_cloverleaf_command($clear_cmd, "Deblocage de '$proc_to_clear'", 1, 0);
                            print "\n" . msg('op_finished', $clear_exit_code) . "\n";
                        }
                    }
                } else { print msg('no_process_found') . "\n"; }
            } else { print msg('cant_get_process_list') . "\n"; }
            print msg('press_enter'); <STDIN>;
        }
        elsif ($choice eq '6') {
            print msg('cleanup_header') . "\n";
            if (prompt_and_stop_site_if_needed("hcisitecleanup")) {
                print msg('cleaning_warning_header') . "\n";
                print msg('confirm_cleanup', $cleanup_command);
                my $confirm_cleanup = <STDIN>;
                if (is_confirmed($confirm_cleanup)) {
                    print msg('launch_cleanup', $cleanup_command) . "\n";
                    my $cleanup_exit_code = execute_cloverleaf_command($cleanup_command, msg('desc_cleanup'), 1, 0, "y\n");
                    print "\n" . msg('op_finished', $cleanup_exit_code) . "\n";
                } else { print msg('cancel_cleanup') . "\n"; }
            }
            print msg('press_enter'); <STDIN>;
        }
        elsif ($choice eq '7') { print "\n" . msg('bye') . "\n"; $menu_exit_code = 0; last; }
        else { print "\n" . msg('choice_invalid', $choice) . "\n"; print msg('press_enter'); <STDIN>; }
    } # Fin while
    return $menu_exit_code;
}

# --- Recuperer le nom du site via showroot ---
# (Code inchange ici...)
sub get_hci_site_name {
    my ($return_basename) = @_; $return_basename //= 0; my $output_showroot = `$showroot_command 2>&1`; my $exit_code_showroot = $? >> 8; my $hci_site_full_path = "Inconnu";
    if ($exit_code_showroot == 0) { if ($output_showroot =~ /HCI site is\s+(.*)/) { $hci_site_full_path = $1; $hci_site_full_path =~ s/\s+$//; } }
    if ($return_basename && $hci_site_full_path ne "Inconnu") { return basename($hci_site_full_path); } else { return $hci_site_full_path; }
}


# ==========================================================
# --- Sous-routines Utilitaires ---
# ==========================================================

# --- Sous-routine pour executer une commande Cloverleaf ---
# (Code inchange ici...)
sub execute_cloverleaf_command {
    my ($command, $description, $print_output_on_success, $suppress_error_output, $input_to_pipe) = @_; $print_output_on_success = 1 if not defined $print_output_on_success; $suppress_error_output = 0 if not defined $suppress_error_output;
    if (!$suppress_error_output) { print msg('separator_line') . "\n"; print msg('cmd_exec_header', $description, $command) . "\n"; print msg('separator_line') . "\n"; }
    my $output = ""; my $exit_code = 1;
    eval { if (defined $input_to_pipe) { my ($wtr, $rdr, $err); my $stdout_h = Symbol::gensym; my $stderr_h = Symbol::gensym; my $pid = open3($wtr, $stdout_h, $stderr_h, $command); print $wtr $input_to_pipe; close $wtr; local $/ = undef; my $stdout_content = <$stdout_h>; my $stderr_content = <$stderr_h>; close $stdout_h; close $stderr_h; $output = ($stdout_content // "") . ($stderr_content // ""); waitpid($pid, 0); $exit_code = $? >> 8; } else { $output = `$command 2>&1`; $exit_code = $? >> 8; } };
    if ($@) { $output = "Erreur interne Perl lors de l'execution: $@"; $exit_code = 255; }
    if ($exit_code == 0) { if (!$suppress_error_output) { print msg('cmd_success', $command) . "\n"; if (length($output) > 0 && $print_output_on_success) { print msg('cmd_output_header') . "\n"; print "----------------------\n"; print $output; print "----------------------\n"; } } }
    else { if (!$suppress_error_output) { print msg('cmd_fail', $command) . "\n"; print msg('cmd_exit_code', $exit_code) . "\n"; if (length($output) > 0) { print msg('cmd_output_captured') . "\n"; print "--------------------------\n"; print $output; print "--------------------------\n"; } else { print msg('cmd_no_output') . "\n"; } } }
    print "\n" unless ($suppress_error_output); return $exit_code;
}

# --- Formater une taille en octets en KB, MB, GB ---
# (Code inchange ici...)
sub format_bytes { my $bytes = shift; return "0 B" if !defined $bytes || $bytes == 0; my @units = ('B', 'KB', 'MB', 'GB', 'TB'); my $i = 0; while ($bytes >= 1024 && $i < $#units) { $bytes /= 1024; $i++; } return sprintf("%.1f %s", $bytes, $units[$i]); }

# --- Calculer la taille totale des fichiers correspondant a un pattern dans un repertoire ---
# (Code inchange ici...)
sub get_dir_size {
    my ($dir, $pattern) = @_;
    my $total_size = 0;
    my $error_msg_key = undef;
    my @error_args = ();

    unless (-d $dir) {
        return (0, 'error_dir_not_found', $dir);
    }
    my $full_pattern = File::Spec->catfile($dir, $pattern);
    my @files = bsd_glob($full_pattern);
    if (!@files && $! && $! != 2) {
        return (0, 'error_dir_read', $dir, $!);
    }

    foreach my $file (@files) {
        if (-f $file && -r $file) {
            my $size = -s $file;
            $total_size += $size if defined $size;
        }
    }
    return ($total_size, undef);
}


# --- Sous-routine pour afficher le resume du statut ---
sub display_status_summary {
    my $overall_exit_code = 0; my $now_string = strftime "%a %d %b %Y %H:%M:%S %Z", localtime; print msg('status_seq', $now_string) . "\n";
    my $hci_root = "Non disponible"; my $hci_site_path = "Non disponible"; my $showroot_ok = 0; my $output_showroot = `$showroot_command 2>&1`; my $exit_code_showroot = $? >> 8;
    if ($exit_code_showroot == 0) { if ($output_showroot =~ /HCI root is\s+(.*)/) { $hci_root = $1; $hci_root =~ s/\s+$//; } if ($output_showroot =~ /HCI site is\s+(.*)/) { $hci_site_path = $1; $hci_site_path =~ s/\s+$//; $showroot_ok = 1 if ($hci_root ne "Non disponible" && $hci_site_path ne "Non disponible"); } } else { print msg('status_fail_showroot', $exit_code_showroot) . "\n"; $overall_exit_code = 1; }
    print msg('hci_root_label', $hci_root) . "\n"; print msg('hci_site_label', $hci_site_path) . "\n\n";
    my $output_hciprocstatus = `$status_command 2>&1`; my $exit_code_status = $? >> 8; my @processes; my $status_ok = 0;
    if ($exit_code_status == 0) { my $in_data_section = 0; for my $line (split /\R/, $output_hciprocstatus) { if ($line =~ /^-{3,}\s+-{3,}/) { $in_data_section = 1; next; } next unless $in_data_section; if ($line =~ /^\s*(\S+)\s+(\S+)/) { push @processes, [$1, $2]; } } $status_ok = 1; } else { my $hint = ($exit_code_status == 69) ? msg('proc_status_fail_hint_monitor_inactive') : ""; print msg('status_fail_proc', $exit_code_status, $hint) . "\n"; $overall_exit_code = 1; }
    print msg('status_proc_header') . "\n"; if ($status_ok && @processes) { printf "    %-15s %s\n", "Processus", "Etat"; printf "    %-15s %s\n", "---------------", "--------"; for my $proc_info (@processes) { printf "    %-15s %s\n", $proc_info->[0], $proc_info->[1]; } } elsif ($status_ok) { print msg('status_proc_none') . "\n"; } else { print msg('status_proc_na') . "\n"; } print "\n";
    my $output_hciconnstatus = `$conn_status_command 2>&1`; my $exit_code_conn_status = $? >> 8; my @connections; my $conn_status_ok = 0;
    if ($exit_code_conn_status == 0) { my $in_conn_data = 0; for my $line (split /\R/, $output_hciconnstatus) { if ($line =~ /^-{3,}\s+-{3,}\s+-{3,}/) { $in_conn_data = 1; next; } next unless $in_conn_data; $line =~ s/^\s+//; my @fields = split /\s+/, $line; if (@fields >= 3) { my ($process, $connection, $state) = @fields[0..2]; my $when = (@fields > 5) ? join(' ', @fields[5..$#fields]) : '(N/A)'; push @connections, [$process, $connection, $state, $when]; } } $conn_status_ok = 1; } else { my $hint = ($exit_code_conn_status == 69) ? msg('proc_status_fail_hint_monitor_inactive') : ""; print msg('status_fail_threads', $exit_code_conn_status, $hint) . "\n"; $overall_exit_code = 1; }
    print msg('status_threads_header') . "\n"; if ($conn_status_ok && @connections) { printf "    %-15s %-15s %-10s %s\n", "Processus", "Connexion", "Etat", "When"; printf "    %-15s %-15s %-10s %s\n", "---------------", "---------------", "----------", "--------------------"; for my $conn_info (@connections) { my $state = $conn_info->[2]; my $colored = 0; if ($IS_WINDOWS && $HAS_WIN32_CONSOLE && $CONSOLE && defined $state && lc($state) eq 'down') { $CONSOLE->Attr($red_attr); $colored = 1; } printf "    %-15s %-15s %-10s %s\n", $conn_info->[0], $conn_info->[1], $state, $conn_info->[3]; if ($IS_WINDOWS && $colored) { $CONSOLE->Attr($normal_attr); } } } elsif ($conn_status_ok) { print msg('status_threads_none') . "\n"; } else { print msg('status_threads_na') . "\n"; } print "\n";
    print msg('status_db_header') . "\n"; my $db_dir = "Non disponible"; my $rlog_size_str = "N/A"; my $elog_size_str = "N/A";
    if ($showroot_ok) {
        $db_dir = File::Spec->catdir($hci_root, $hci_site_path, 'exec', 'databases');
        my ($rlog_bytes, $rlog_err_key, @rlog_err_args) = get_dir_size($db_dir, 'rlog*');
        if (defined $rlog_err_key) {
            print msg('status_rlog_err', msg($rlog_err_key, @rlog_err_args)) . "\n";
        } else {
            $rlog_size_str = format_bytes($rlog_bytes);
        }
        my ($elog_bytes, $elog_err_key, @elog_err_args) = get_dir_size($db_dir, 'elog*');
        if (defined $elog_err_key) {
            print msg('status_elog_err', msg($elog_err_key, @elog_err_args)) . "\n";
        } else {
            $elog_size_str = format_bytes($elog_bytes);
        }
    } else { print msg('status_showroot_fail') . "\n"; }
    my $recovery_count = "Non disponible"; my $output_recovery_count = `$dbdump_recovery_count_command 2>&1`; my $exit_code_recovery_count = $? >> 8; if ($exit_code_recovery_count == 0) { $output_recovery_count =~ s/^\s+|\s+$//g; $recovery_count = $output_recovery_count if $output_recovery_count =~ /^\d+$/; } else { print msg('status_rec_count_fail', $exit_code_recovery_count) . "\n"; } printf "    %-15s : %-15s (Taille: %s)\n", "Recovery Msgs", $recovery_count, $rlog_size_str;
    my $error_count = "Non disponible"; my $output_error_count = `$dbdump_error_count_command 2>&1`; my $exit_code_error_count = $? >> 8; if ($exit_code_error_count == 0) { $output_error_count =~ s/^\s+|\s+$//g; $error_count = $output_error_count if $output_error_count =~ /^\d+$/; } else { print msg('status_err_count_fail', $exit_code_error_count) . "\n"; } printf "    %-15s : %-15s (Taille: %s)\n", "Error Msgs", $error_count, $elog_size_str;
    return $overall_exit_code;
}

# --- Sous-routine pour afficher l'aide (usage) ---
sub print_usage {
    my $script_name = basename($0);
    print STDERR msg('usage_header', $script_name) . "\n\n";
    print STDERR msg('usage_actions') . "\n";
    print STDERR msg('usage_start') . "\n";
    print STDERR msg('usage_stop') . "\n";
    print STDERR msg('usage_status') . "\n";
    print STDERR msg('usage_menu') . "\n";
    print STDERR msg('usage_help') . "\n\n";
    if ($IS_WINDOWS) {
        print STDERR msg('usage_windows_note') . "\n";
    }
    print STDERR msg('usage_notes') . "\n";
}
# --- Fin Sous-routine print_usage ---
