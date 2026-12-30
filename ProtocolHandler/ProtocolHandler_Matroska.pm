package Plugins::MultichannelAudio::ProtocolHandler::ProtocolHandler_Matroska;

use strict;
use warnings;

use Fcntl qw(SEEK_SET SEEK_CUR);
use Scalar::Util qw(blessed);
use Symbol qw(gensym);
use Time::HiRes ();

use Slim::Utils::Log;
use Slim::Utils::Misc;
use Plugins::MultichannelAudio::Format::Matroska;

my $log = logger('plugin.multichannelaudio');

my %META_CACHE;
my @META_CACHE_ORDER;
my %LAST_CHAPTER_EOF;

sub _client_eof_key {
	my ($client) = @_;
	local $@;
	return '_global' unless defined $client;
	if (blessed($client)) {
		if ($client->can('master')) {
			my $m = eval { $client->master() };
			$client = $m if defined $m && blessed($m);
		}
		if ($client->can('id')) {
			my $id = eval { $client->id() };
			return $id if defined $id && length $id;
		}
	}
	return "$client";
}

sub clear_client_eof {
	my ($client) = @_;
	if (!defined $client) {
		%LAST_CHAPTER_EOF = ();
		return;
	}
	delete $LAST_CHAPTER_EOF{ _client_eof_key($client) };
	if (blessed($client) && $client->can('id')) {
		local $@;
		my $raw_id = eval { $client->id() };
		delete $LAST_CHAPTER_EOF{$raw_id} if defined $raw_id && length $raw_id;
	}
	delete $LAST_CHAPTER_EOF{'_global'};
}

sub _cached_meta {
	my ($file) = @_;
	return undef unless defined $file;
	my @st = stat($file);
	return undef unless @st && -f _;
	my ($fsize, $fmtime) = ($st[7] || 0, $st[9] || 0);
	my $key = join("\x00", $file, $fsize, $fmtime);
	return $META_CACHE{$key} if exists $META_CACHE{$key};

	local $@;
	my $meta = eval { Plugins::MultichannelAudio::Format::Matroska->parse($file, { file_size => $fsize }) };
	if ($meta) {
		if (@META_CACHE_ORDER >= 16) {
			my $evict = shift @META_CACHE_ORDER;
			delete $META_CACHE{$evict};
		}
		$META_CACHE{$key} = $meta;
		push @META_CACHE_ORDER, $key;
	}
	return $meta;
}

sub isPlaylistURL { 0 }

sub canDoAction {
	my ($class, $client, $url, $action) = @_;
	return 1 if $action eq 'pause' || $action eq 'stop' || $action eq 'seek';
	return 0;
}

sub canDirectStream {
	return 0;
}

sub canSeek {
	return 1;
}

sub getSeekData {
	my ($class, $client, $song, $newtime) = @_;
	return undef unless defined $newtime && $newtime >= 0;
	return {
		timeOffset => $newtime + 0,
	};
}

sub getFormatForURL {
	my ($class, $url) = @_;
	local $@;
	if (defined $url && eval { Slim::Schema->dbh }) {
		my $track = eval { Slim::Schema->objectForUrl({ url => $url }) };
		if ($track && blessed($track) && $track->can('content_type')) {
			my $ct = $track->content_type;
			return $ct if defined $ct && length $ct;
		}
	}
	return 'thd'    if defined $url && $url =~ /type=thd/;
	return 'ec3'    if defined $url && $url =~ /type=ec3/;
	return 'dtshd'  if defined $url && $url =~ /type=dtshd/;
	return 'mchflc' if defined $url && $url =~ /type=mchflc/;
	return 'thd';
}

sub isRemote { 1 }

sub contentType { ${*{$_[0]}}{content_type} }
sub opened      { 0 }
sub bitrate     { ${*{$_[0]}}{bitrate} }

sub new {
	my $class = shift;
	local $@;
	my ($client, $url, $track, $song);

	if (@_ == 1 && ref $_[0] eq 'HASH') {
		my $args = $_[0];
		$url    = $args->{url};
		$client = $args->{client};
		$song   = $args->{song};
		$track  = $args->{track} || ($song && blessed($song) && $song->can('currentTrack') ? $song->currentTrack() : undef);
	} else {
		($client, $url, $track) = @_;
	}
	if (!$client && $song && blessed($song) && $song->can('master')) {
		$client = eval { $song->master() };
	}

	return undef unless defined $url;

	my $furl = $url;
	$furl =~ s{^mka://}{file://}i;
	$furl =~ s/#([^#]+)$//;
	my $fragment = $1;

	my $file = Slim::Utils::Misc::pathFromFileURL($furl);

	if (!$track && eval { Slim::Schema->dbh }) {
		$track = eval { Slim::Schema->objectForUrl({ url => $url }) };
	}

	my $seekdata    = ($song && blessed($song) && $song->can('seekdata')) ? $song->seekdata() : undef;
	my $time_offset = ($seekdata && ref $seekdata eq 'HASH' && defined $seekdata->{timeOffset} && $seekdata->{timeOffset} > 0)
		? ($seekdata->{timeOffset} + 0)
		: 0;

	if ($time_offset > 0 && $song && blessed($song) && $song->can('startOffset')) {
		$song->startOffset($time_offset);
	}

	my $meta = _cached_meta($file);
	my $timecode_scale = ($meta && $meta->{timecode_scale}) ? $meta->{timecode_scale} : 1_000_000;
	my ($start_offset, $seg_end, $target_track) = (
		($meta && $meta->{first_cluster}) ? int($meta->{first_cluster}) : 0,
		($meta && $meta->{seg_end})       ? int($meta->{seg_end})       : 0,
		($meta && $meta->{track_number})  ? int($meta->{track_number})  : 1,
	);
	my ($end_offset, $start_ns, $end_ns) = ($seg_end, 0, undef);

	if (defined $fragment && $fragment =~ /^(\d+)-(\d+)-t(\d+)$/) {
		$start_offset = int($1);
		$end_offset   = int($2);
		$target_track = int($3);
	} elsif (defined $fragment && $fragment =~ /^([\d.]+)-([\d.]+)$/) {
		my ($t_start, $t_end) = ($1 + 0, $2 + 0);
		my $play_start = $t_start + $time_offset;
		if ($t_end > 0 && $play_start > $t_end) {
			$play_start = $t_end;
		}
		if ($meta) {
			my $c_start = Plugins::MultichannelAudio::Format::Matroska->find_cluster_offset_for_time($meta, $play_start);
			$start_offset = int($c_start) if defined $c_start && $c_start > 0;
		} elsif ($track && blessed($track) && $track->can('offset') && defined $track->offset && $track->offset > 0) {
			$start_offset = int($track->offset);
		}
		$start_ns = int($play_start * 1_000_000_000) if $play_start > 0;
		$end_ns   = int($t_end * 1_000_000_000)      if $t_end > 0;
	} else {
		if ($time_offset > 0 && $meta) {
			my $c_start = Plugins::MultichannelAudio::Format::Matroska->find_cluster_offset_for_time($meta, $time_offset);
			$start_offset = int($c_start) if defined $c_start && $c_start > 0;
			$start_ns     = int($time_offset * 1_000_000_000);
		} elsif ($track && blessed($track) && $track->can('offset') && defined $track->offset && $track->offset > 0) {
			$start_offset = int($track->offset);
		}
	}

	my $ctype = ($track && blessed($track) && $track->can('content_type') && $track->content_type)
		? lc($track->content_type)
		: $class->getFormatForURL($url);

	my $codec_id    = ($meta && $meta->{codec_id})    ? $meta->{codec_id}         : '';
	my $sample_rate = ($meta && $meta->{sample_rate}) ? int($meta->{sample_rate}) : 48000;
	my $frame_dur_ns = Plugins::MultichannelAudio::Format::Matroska::frame_duration_ns($codec_id, $sample_rate);

	my $fh = gensym();
	if (!open($fh, '<:raw', $file)) {
		$log->error("Matroska protocol handler failed to open: $file");
		return undef;
	}

	if ($start_offset > 0) {
		seek($fh, $start_offset, SEEK_SET);
	}

	# For A_FLAC inside Matroska, prepend the fLaC + STREAMINFO header from CodecPrivate
	my $out_buf = '';
	if ($codec_id eq 'A_FLAC' && $meta && defined $meta->{codec_private}) {
		$out_buf = $meta->{codec_private};
	}

	# Bound per-player chapter-EOF state (24h safeguard + 32-entry cap); SlimProto strm 'q'/'f'
	# flushes clear active client entries immediately without imposing a buffer-drain timeout.
	my $now = Time::HiRes::time();
	for my $k (keys %LAST_CHAPTER_EOF) {
		delete $LAST_CHAPTER_EOF{$k} if ($now - ($LAST_CHAPTER_EOF{$k}{ts} || 0)) > 86_400;
	}
	if (scalar(keys %LAST_CHAPTER_EOF) > 32) {
		my ($oldest_k) = sort { ($LAST_CHAPTER_EOF{$a}{ts} || 0) <=> ($LAST_CHAPTER_EOF{$b}{ts} || 0) } keys %LAST_CHAPTER_EOF;
		delete $LAST_CHAPTER_EOF{$oldest_k} if defined $oldest_k;
	}

	# Preserve every access unit on contiguous chapter boundaries; align on Major Sync (0xF8726FBA)
	# or E-AC-3 syncword (0x0B77) whenever seeking ($time_offset > 0), flushing, or jumping non-contiguously.
	my $eof_key  = _client_eof_key($client);
	my $prev_eof = delete $LAST_CHAPTER_EOF{$eof_key};
	my $is_contiguous = ($time_offset == 0 && $start_ns > 0 && $prev_eof
		&& defined $prev_eof->{file} && $prev_eof->{file} eq $file
		&& ($prev_eof->{target_track} || 1) == $target_track
		&& defined $prev_eof->{end_ns}
		&& abs($prev_eof->{end_ns} - $start_ns) <= 2_000_000) ? 1 : 0;
	if ($is_contiguous) {
		$start_ns = $prev_eof->{end_ns};
	}
	my $need_sync    = (($codec_id eq 'A_TRUEHD' || $codec_id eq 'A_EAC3') && $start_ns > 0 && !$is_contiguous) ? 1 : 0;
	my $preroll_done = ($start_ns > 0 && !$is_contiguous && $timecode_scale > 0) ? 0 : 1;

	if ($log->is_debug) {
		$log->debug(sprintf(
			"Direct-streaming MKA %s (ct=%s track=%d offset=%d seek=%.3fs start_ns=%d end_ns=%s contiguous=%d sync=%d)",
			$file, $ctype, $target_track, $start_offset, $time_offset, $start_ns, ($end_ns // 'EOF'), $is_contiguous, $need_sync
		));
	}

	my $self = gensym();
	bless $self, $class;
	*$self = {
		fh             => $fh,
		url            => $url,
		file           => $file,
		eof_key        => $eof_key,
		content_type   => $ctype,
		codec_id       => $codec_id,
		frame_dur_ns   => $frame_dur_ns,
		need_sync      => $need_sync,
		is_contiguous  => $is_contiguous,
		preroll_done   => $preroll_done,
		bitrate        => ($meta && $meta->{bitrate}) ? int($meta->{bitrate}) : undef,
		end_offset     => $end_offset,
		start_ns       => $start_ns,
		end_ns         => $end_ns,
		timecode_scale => $timecode_scale,
		cluster_tc     => 0,
		target_track   => $target_track,
		eof            => 0,
		out_buf        => $out_buf,
	};

	return $self;
}

sub _append_frames {
	my ($st, $rel_tc, $frames) = @_;
	my $block_ns = ($st->{cluster_tc} + ($rel_tc || 0)) * $st->{timecode_scale};
	my $fdur     = $st->{frame_dur_ns} || 0;
	my $start_ns = $st->{start_ns} || 0;
	my $end_ns   = $st->{end_ns};
	my $tol_ns   = $fdur > 0 ? int($fdur / 4) : 500_000;

	for my $fi (0 .. $#$frames) {
		my $frame_ns = $block_ns + int($fi * $fdur);
		if (defined $end_ns && ($frame_ns + $tol_ns) >= $end_ns) {
			$st->{eof} = 1;
			$LAST_CHAPTER_EOF{ $st->{eof_key} } = {
				file         => $st->{file},
				target_track => $st->{target_track},
				end_ns       => $end_ns,
				ts           => Time::HiRes::time(),
			};
			last;
		}
		next if $start_ns > 0 && ($frame_ns + $tol_ns) < $start_ns;

		my $f = $frames->[$fi];
		if ($st->{need_sync}) {
			if (($st->{codec_id} || '') eq 'A_EAC3') {
				next unless length($f) >= 6 && substr($f, 0, 2) eq "\x0B\x77";
			} else {
				next unless length($f) >= 22 && substr($f, 4, 4) eq "\xF8\x72\x6F\xBA";
			}
			$st->{need_sync} = 0;
		}
		$st->{out_buf} .= $f;
	}
}

sub sysread {
	my $self   = shift;
	my $bRef   = \$_[0];
	my $bytes  = $_[1];
	my $offset = $_[2] || 0;

	my $st = *$self;
	my $fh = $st->{fh};
	return 0 unless $fh;

	# If we have enough data already unpacked, return it
	if (length($st->{out_buf}) >= $bytes) {
		my $chunk = substr($st->{out_buf}, 0, $bytes, '');
		if ($offset) {
			substr($$bRef, $offset) = $chunk;
		} else {
			$$bRef = $chunk;
		}
		return $bytes;
	}

	# Otherwise read EBML elements until we have enough access units or hit chapter/segment end
	while (!$st->{eof} && length($st->{out_buf}) < $bytes) {
		my $cur_pos = tell($fh);
		if ($st->{end_offset} && $cur_pos >= $st->{end_offset}) {
			$st->{eof} = 1;
			last;
		}

		my $id = Plugins::MultichannelAudio::Format::Matroska::_fh_read_id($fh);
		if (!defined $id) {
			$st->{eof} = 1;
			last;
		}

		my ($sz, $unk) = Plugins::MultichannelAudio::Format::Matroska::_fh_read_size($fh);
		if (!defined $sz) {
			$st->{eof} = 1;
			last;
		}

		if ($id == Plugins::MultichannelAudio::Format::Matroska::ID_CLUSTER) {
			next;
		} elsif ($id == Plugins::MultichannelAudio::Format::Matroska::ID_CLUSTER_TIMECODE) {
			if ($unk || $sz > 8) {
				$st->{eof} = 1;
				last;
			}
			my $tc_bytes;
			if (read($fh, $tc_bytes, $sz) == $sz) {
				$st->{cluster_tc} = Plugins::MultichannelAudio::Format::Matroska::_decode_uint($tc_bytes);
			} else {
				$st->{eof} = 1;
				last;
			}
		} elsif ($id == Plugins::MultichannelAudio::Format::Matroska::ID_SIMPLE_BLOCK) {
			if ($unk) {
				$st->{eof} = 1;
				last;
			}
			my $blk;
			if (!$st->{preroll_done} && $sz >= 4) {
				my $hdr_len = $sz < 6 ? $sz : 6;
				my $hdr;
				if (read($fh, $hdr, $hdr_len) != $hdr_len) {
					$st->{eof} = 1;
					last;
				}
				my $hpos = 0;
				my ($htrack) = Plugins::MultichannelAudio::Format::Matroska::_buf_read_size(\$hdr, \$hpos, $hdr_len);
				if (defined $htrack && ($hpos + 2) <= $hdr_len) {
					my $hrel_tc  = unpack('s>', substr($hdr, $hpos, 2));
					my $block_ns = ($st->{cluster_tc} + $hrel_tc) * $st->{timecode_scale};
					# Fast-skip blocks more than 100 ms before start_ns without reading/unpacking audio payloads
					if ($block_ns < ($st->{start_ns} - 100_000_000)) {
						my $rem_skip = $sz - $hdr_len;
						if ($rem_skip > 0 && !seek($fh, $rem_skip, SEEK_CUR)) {
							$st->{eof} = 1;
							last;
						}
						next;
					}
					$st->{preroll_done} = 1 if $htrack == $st->{target_track};
				}
				my $rem = $sz - $hdr_len;
				if ($rem > 0) {
					my $tail;
					if (read($fh, $tail, $rem) != $rem) {
						$st->{eof} = 1;
						last;
					}
					$blk = $hdr . $tail;
				} else {
					$blk = $hdr;
				}
			} elsif (read($fh, $blk, $sz) != $sz) {
				$st->{eof} = 1;
				last;
			}
			my ($tnum, $rel_tc, $frames) = Plugins::MultichannelAudio::Format::Matroska::unpack_block(\$blk);
			if (defined $tnum && $tnum == $st->{target_track} && $frames && @$frames) {
				_append_frames($st, $rel_tc, $frames);
			}
		} elsif ($id == Plugins::MultichannelAudio::Format::Matroska::ID_BLOCK_GROUP) {
			if ($unk) {
				$st->{eof} = 1;
				last;
			}
			my $bg;
			if (read($fh, $bg, $sz) == $sz) {
				my ($p, $e) = (0, $sz);
				while ($p < $e && !$st->{eof}) {
					my $gid = Plugins::MultichannelAudio::Format::Matroska::_buf_read_id(\$bg, \$p, $e) // last;
					my ($gsz, $gunk) = Plugins::MultichannelAudio::Format::Matroska::_buf_read_size(\$bg, \$p, $e);
					last unless defined $gsz && !$gunk && ($p + $gsz) <= $e;
					if ($gid == Plugins::MultichannelAudio::Format::Matroska::ID_BLOCK) {
						my $blk = substr($bg, $p, $gsz);
						my ($tnum, $rel_tc, $frames) = Plugins::MultichannelAudio::Format::Matroska::unpack_block(\$blk);
						if (defined $tnum && $tnum == $st->{target_track} && $frames && @$frames) {
							_append_frames($st, $rel_tc, $frames);
						}
					}
					$p += $gsz;
				}
			} else {
				$st->{eof} = 1;
				last;
			}
		} else {
			if ($unk) {
				$st->{eof} = 1;
				last;
			}
			# Skip other elements (Cues, Tags, Attachments, Void, etc.)
			seek($fh, $sz, SEEK_CUR);
		}
	}

	my $len = length($st->{out_buf});
	if ($len > 0) {
		my $take = ($len > $bytes) ? $bytes : $len;
		my $chunk = substr($st->{out_buf}, 0, $take, '');
		if ($offset) {
			substr($$bRef, $offset) = $chunk;
		} else {
			$$bRef = $chunk;
		}
		return $take;
	}

	return 0; # EOF
}

sub close {
	my $self = shift;
	my $st = *$self;
	if ($st->{fh}) {
		close($st->{fh});
		delete $st->{fh};
	}
}

1;
