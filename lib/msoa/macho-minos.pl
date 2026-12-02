#!/usr/bin/perl
#
# msoa-machominos
#
# Lower (or with --set, exactly set) the minimum macOS version recorded in a
# Mach-O file. dyld refuses to load an image whose LC_BUILD_VERSION minos is
# newer than the running OS, so this is what lets an app built for macOS 12
# start on macOS 10.15.
#
#   macho-minos.pl <file> <version> [--set]
#
# Handles 32/64-bit, both endiannesses and universal (fat) binaries.
# Prints "<old> -> <new>" once per patched load command, nothing otherwise.
# Exit codes: 0 ok, 2 unreadable or not Mach-O, 64 usage.

use strict;
use warnings;

my ($path, $version, $mode) = @ARGV;
if (!defined $path || !defined $version) {
    print STDERR "usage: macho-minos.pl <file> <version> [--set]\n";
    exit 64;
}
my $force = (defined $mode && $mode eq '--set') ? 1 : 0;

sub version_to_int {
    my @parts = split(/\./, shift);
    my $major = defined $parts[0] ? int($parts[0]) : 0;
    my $minor = defined $parts[1] ? int($parts[1]) : 0;
    my $patch = defined $parts[2] ? int($parts[2]) : 0;
    return ((($major & 0xffff) << 16) | (($minor & 0xff) << 8) | ($patch & 0xff));
}

sub version_to_string {
    my $value = shift;
    my $major = ($value >> 16) & 0xffff;
    my $minor = ($value >> 8) & 0xff;
    my $patch = $value & 0xff;
    return $patch ? sprintf('%d.%d.%d', $major, $minor, $patch)
                  : sprintf('%d.%d', $major, $minor);
}

my $want = version_to_int($version);

my $data = '';
open(my $in, '<:raw', $path) or do {
    print STDERR "cannot read $path: $!\n";
    exit 2;
};
{
    local $/;
    $data = <$in>;
}
close $in;
if (!defined $data || length($data) < 32) {
    print STDERR "not a Mach-O file: $path\n";
    exit 2;
}

my $patched = 0;

sub patch_macho {
    my ($dref, $base) = @_;
    return 0 if $base + 32 > length($$dref);

    my $magic = unpack('N', substr($$dref, $base, 4));
    my ($swap, $is64);
    if ($magic == 0xfeedface) { $swap = 0; $is64 = 0; }
    elsif ($magic == 0xfeedfacf) { $swap = 0; $is64 = 1; }
    elsif ($magic == 0xcefaedfe) { $swap = 1; $is64 = 0; }
    elsif ($magic == 0xcffaedfe) { $swap = 1; $is64 = 1; }
    else { return 0; }

    my $read32 = sub {
        my $off = shift;
        my $raw = unpack('N', substr($$dref, $off, 4));
        return $swap ? unpack('N', pack('V', $raw)) : $raw;
    };
    my $write32 = sub {
        my ($off, $value) = @_;
        substr($$dref, $off, 4) = $swap ? pack('V', $value) : pack('N', $value);
    };

    my $ncmds = $read32->($base + 16);
    return 0 if !$ncmds || $ncmds > 4096;

    my $off = $base + ($is64 ? 32 : 28);
    my $count = 0;

    for (my $i = 0; $i < $ncmds; $i++) {
        last if $off + 8 > length($$dref);
        my $cmd = $read32->($off);
        my $cmdsize = $read32->($off + 4);
        last if $cmdsize < 8;
        last if $off + $cmdsize > length($$dref);

        if ($cmd == 0x32) {    # LC_BUILD_VERSION
            my $platform = $read32->($off + 8);
            if ($platform == 1) {    # PLATFORM_MACOS
                my $minos_off = $off + 12;
                my $old = $read32->($minos_off);
                if ($force || $old > $want) {
                    $write32->($minos_off, $want);
                    print version_to_string($old), ' -> ', version_to_string($want), "\n";
                    $count++;
                }
            }
        }
        elsif ($cmd == 0x24) {    # LC_VERSION_MIN_MACOSX
            my $minos_off = $off + 8;
            my $old = $read32->($minos_off);
            if ($force || $old > $want) {
                $write32->($minos_off, $want);
                print version_to_string($old), ' -> ', version_to_string($want), "\n";
                $count++;
            }
        }

        $off += $cmdsize;
    }
    return $count;
}

my $magic_be = unpack('N', substr($data, 0, 4));

if ($magic_be == 0xcafebabe || $magic_be == 0xcafebabf) {
    my $fat64 = ($magic_be == 0xcafebabf);
    my $nfat = unpack('N', substr($data, 4, 4));
    my $off = 8;
    for (my $i = 0; $i < $nfat; $i++) {
        if ($fat64) {
            last if $off + 32 > length($data);
            my $hi = unpack('N', substr($data, $off + 8, 4));
            my $lo = unpack('N', substr($data, $off + 12, 4));
            $patched += patch_macho(\$data, $hi * 4294967296 + $lo);
            $off += 32;
        }
        else {
            last if $off + 20 > length($data);
            my $slice = unpack('N', substr($data, $off + 8, 4));
            $patched += patch_macho(\$data, $slice);
            $off += 20;
        }
    }
}
else {
    $patched += patch_macho(\$data, 0);
}

if ($patched > 0) {
    open(my $out, '>:raw', $path) or do {
        print STDERR "cannot write $path: $!\n";
        exit 2;
    };
    print $out $data;
    close $out;
}

exit 0;
