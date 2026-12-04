#!/usr/bin/perl
#
# MSoA convert — minimal ISO9660 writer/reader for transport wrappers.
#
# The images this tool writes are deliberately small: 16 empty system sectors,
# a primary volume descriptor, a terminator, two one-entry path tables (LE and
# BE), one root directory sector and then the file data. Only root files with
# short uppercase names are stored — PAYLOAD.ZIP plus README.TXT — because the
# payload itself is a zip that already carries long names and directories.
# That keeps the writer (and the reader) small enough to ship as pure perl /
# pure PowerShell with no mkisofs, no hdiutil and no administrator.
#
# Usage:
#   perl convert-iso.pl create <out.iso> <payload.zip> [VOLID]
#   perl convert-iso.pl extract <in.iso> <outdir>
#   perl convert-iso.pl is-iso <file>
#
# create embeds PAYLOAD.ZIP and a generated README.TXT.
# extract writes every root file into outdir and prints each path on stdout.
# is-iso exits 0 for an ISO9660 image, 1 otherwise.
#
use strict;
use warnings;

my $SECTOR = 2048;

sub both16 { my ($v) = @_; return pack("v", $v) . pack("n", $v); }
sub both32 { my ($v) = @_; return pack("V", $v) . pack("N", $v); }

# dir_record($extent, $size, $flags, $ident_bytes) — identifier without ";1".
sub dir_record {
    my ($extent, $size, $flags, $ident) = @_;
    my $idlen = length($ident);
    my $date = pack("C7", 125, 1, 1, 12, 0, 0, 0); # 2025-01-01 12:00 UTC
    my $rec = "\0";               # length placeholder
    $rec .= "\0";                 # ext attr length
    $rec .= both32($extent);
    $rec .= both32($size);
    $rec .= $date;
    $rec .= pack("C", $flags);
    $rec .= pack("C", 0);         # file unit size
    $rec .= pack("C", 0);         # interleave gap
    $rec .= both16(1);            # volume sequence
    $rec .= pack("C", $idlen);
    $rec .= $ident;
    if ($idlen % 2 == 0) { $rec .= "\0"; } # records stay even-sized
    substr($rec, 0, 1) = pack("C", length($rec));
    return $rec;
}

sub read_file {
    my ($path) = @_;
    open(my $fh, "<", $path) or die "cannot read $path: $!\n";
    binmode($fh);
    local $/;
    my $data = <$fh>;
    close($fh);
    return $data;
}

sub cmd_create {
    my ($out, $payload_path, $volid) = @_;
    $volid = "MSOA" unless defined $volid && $volid ne "";
    $volid = uc($volid);
    $volid =~ s/[^A-Z0-9_]/_/g;
    $volid = substr($volid, 0, 32);
    my $payload = read_file($payload_path);
    my $readme = "Created by MSoA convert.\r\n"
        . "This image is a transport wrapper: it carries PAYLOAD.ZIP.\r\n"
        . "On macOS, mount it and expand PAYLOAD.ZIP, or run:\r\n"
        . "  msoa convert image.iso -e zip\r\n";
    my @files = (
        ["PAYLOAD.ZIP", $payload],
        ["README.TXT",  $readme],
    );
    my $root_sector = 20;
    my $data_start  = 21;
    my %extent;
    my $cur = $data_start;
    for my $f (@files) {
        my $sz = length($f->[1]);
        $extent{$f->[0]} = $cur;
        my $sec = int(($sz + $SECTOR - 1) / $SECTOR);
        $sec = 1 if $sec < 1;
        $cur += $sec;
    }
    my $vol_space = $cur;
    my $img = "\0" x ($vol_space * $SECTOR);

    # --- primary volume descriptor (sector 16) ---
    my $pvd = "\0" x $SECTOR;
    substr($pvd, 0, 1) = pack("C", 1);
    substr($pvd, 1, 5) = "CD001";
    substr($pvd, 6, 1) = pack("C", 1);
    substr($pvd, 8, 32) = (" " x 32);
    my $vid = $volid . (" " x 32);
    substr($pvd, 40, 32) = substr($vid, 0, 32);
    substr($pvd, 80, 8) = both32($vol_space);
    substr($pvd, 120, 4) = both16(1);
    substr($pvd, 124, 4) = both16(1);
    substr($pvd, 128, 4) = both16($SECTOR);
    substr($pvd, 132, 8) = both32(10); # one root path-table entry
    substr($pvd, 140, 4) = pack("V", 18);
    substr($pvd, 144, 4) = pack("V", 0);
    substr($pvd, 148, 4) = pack("N", 19);
    substr($pvd, 152, 4) = pack("N", 0);
    my $root_rec = dir_record($root_sector, $SECTOR, 2, "\0");
    substr($pvd, 156, length($root_rec)) = $root_rec;
    for my $span ([190, 318], [318, 446], [446, 574], [574, 702]) {
        for (my $i = $span->[0]; $i < $span->[1]; $i++) {
            substr($pvd, $i, 1) = " " if substr($pvd, $i, 1) eq "\0";
        }
    }
    substr($img, 16 * $SECTOR, $SECTOR) = $pvd;

    # --- terminator (sector 17) ---
    my $term = "\0" x $SECTOR;
    substr($term, 0, 1) = pack("C", 255);
    substr($term, 1, 5) = "CD001";
    substr($term, 6, 1) = pack("C", 1);
    substr($img, 17 * $SECTOR, $SECTOR) = $term;

    # --- path tables (sectors 18/19): root only ---
    my $le = "\0" x $SECTOR;
    substr($le, 0, 1) = pack("C", 1);
    substr($le, 1, 1) = pack("C", 0);
    substr($le, 2, 4) = pack("V", $root_sector);
    substr($le, 6, 2) = pack("v", 1);
    substr($le, 8, 1) = "\0";
    substr($le, 9, 1) = "\0";
    substr($img, 18 * $SECTOR, $SECTOR) = $le;
    my $be = "\0" x $SECTOR;
    substr($be, 0, 1) = pack("C", 1);
    substr($be, 1, 1) = pack("C", 0);
    substr($be, 2, 4) = pack("N", $root_sector);
    substr($be, 6, 2) = pack("n", 1);
    substr($be, 8, 1) = "\0";
    substr($be, 9, 1) = "\0";
    substr($img, 19 * $SECTOR, $SECTOR) = $be;

    # --- root directory (sector 20) ---
    my $root = "\0" x $SECTOR;
    my $pos = 0;
    for my $pair (["\0", 2], ["\1", 2]) {
        my $r = dir_record($root_sector, $SECTOR, $pair->[1], $pair->[0]);
        substr($root, $pos, length($r)) = $r;
        $pos += length($r);
    }
    for my $f (@files) {
        my $r = dir_record($extent{$f->[0]}, length($f->[1]), 0, $f->[0] . ";1");
        substr($root, $pos, length($r)) = $r;
        $pos += length($r);
    }
    substr($img, 20 * $SECTOR, $SECTOR) = $root;

    for my $f (@files) {
        substr($img, $extent{$f->[0]} * $SECTOR, length($f->[1])) = $f->[1];
    }

    open(my $oh, ">", $out) or die "cannot write $out: $!\n";
    binmode($oh);
    print {$oh} $img;
    close($oh);
    return 0;
}

sub cmd_is_iso {
    my ($path) = @_;
    open(my $fh, "<", $path) or exit(1);
    binmode($fh);
    seek($fh, 16 * $SECTOR, 0) or exit(1);
    my $buf;
    my $n = read($fh, $buf, 6);
    close($fh);
    if (defined $n && $n == 6 && substr($buf, 1, 5) eq "CD001") { exit(0); }
    exit(1);
}

sub cmd_extract {
    my ($in, $outdir) = @_;
    mkdir $outdir unless -d $outdir;
    my $img = read_file($in);
    my $total = length($img);
    die "not an ISO9660 image: $in\n"
        unless $total >= 21 * $SECTOR
        && substr($img, 16 * $SECTOR + 1, 5) eq "CD001";
    my $pvd = substr($img, 16 * $SECTOR, $SECTOR);
    my $rext  = unpack("V", substr($pvd, 156 + 2, 4));
    my $rsize = unpack("V", substr($pvd, 156 + 10, 4));
    my $root = substr($img, $rext * $SECTOR, $rsize);
    my $pos = 0;
    my @wrote;
    while ($pos < length($root)) {
        my $len = unpack("C", substr($root, $pos, 1));
        if ($len == 0) {
            my $next = (int($pos / $SECTOR) + 1) * $SECTOR;
            last if $next <= $pos || $next >= length($root);
            $pos = $next;
            next;
        }
        my $flags = unpack("C", substr($root, $pos + 25, 1));
        my $idlen = unpack("C", substr($root, $pos + 32, 1));
        my $ident = substr($root, $pos + 33, $idlen);
        my $ext = unpack("V", substr($root, $pos + 2, 4));
        my $sz  = unpack("V", substr($root, $pos + 10, 4));
        if ($ident ne "\0" && $ident ne "\1" && $flags != 2) {
            my $name = $ident;
            $name =~ s/;1$//;
            $name =~ s/[^A-Za-z0-9_.]/_/g;
            my $data = substr($img, $ext * $SECTOR, $sz);
            my $dest = "$outdir/$name";
            open(my $fh, ">", $dest) or die "cannot write $dest: $!\n";
            binmode($fh);
            print {$fh} $data;
            close($fh);
            push(@wrote, $dest);
            print "$dest\n";
        }
        $pos += $len;
    }
    return 0;
}

my $cmd = shift(@ARGV) || "";
if ($cmd eq "create") {
    my ($out, $payload, $volid) = @ARGV;
    die "usage: convert-iso.pl create <out.iso> <payload.zip> [VOLID]\n"
        unless defined $out && defined $payload;
    exit(cmd_create($out, $payload, $volid));
} elsif ($cmd eq "extract") {
    my ($in, $outdir) = @ARGV;
    die "usage: convert-iso.pl extract <in.iso> <outdir>\n"
        unless defined $in && defined $outdir;
    exit(cmd_extract($in, $outdir));
} elsif ($cmd eq "is-iso") {
    my ($file) = @ARGV;
    die "usage: convert-iso.pl is-iso <file>\n" unless defined $file;
    cmd_is_iso($file);
} else {
    die "usage: convert-iso.pl create|extract|is-iso ...\n";
}
