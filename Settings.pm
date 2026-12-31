package Plugins::MultichannelAudio::Settings;

use strict;
use warnings;

use base qw(Slim::Web::Settings);

use Slim::Player::Client;
use Slim::Utils::Prefs;

my $prefs = preferences('plugin.multichannelaudio');

sub name {
	return Slim::Web::HTTP::CSRF->protectName('PLUGIN_MULTICHANNEL_AUDIO_SETTINGS');
}

sub page {
	return Slim::Web::HTTP::CSRF->protectURI('plugins/MultichannelAudio/settings/basic.html');
}

sub prefs {
	return ($prefs, qw(ffprobe_path append_title_tags));
}

sub handler {
	my ($class, $client, $params, $callback, @args) = @_;

	my @capable_players = grep {
		Plugins::MultichannelAudio::Plugin::isMultichannelCapable($_)
	} sort { lc($a->name || '') cmp lc($b->name || '') } Slim::Player::Client::clients();

	if ($params->{saveSettings}) {
		for my $p (@capable_players) {
			my $id     = $p->id;
			my $cprefs = $prefs->client($p);
			my $caps   = Plugins::MultichannelAudio::Plugin::playerCapabilities($p);
			$cprefs->set('player_enabled', $params->{"player_enabled_$id"} ? 1 : 0);
			if ($caps->{ec3} || $caps->{thd} || $caps->{dtshd}) {
				$cprefs->set('allow_bitstream',       $params->{"allow_bitstream_$id"}       ? 1 : 0);
				$cprefs->set('allow_bitstream_thd',   $params->{"allow_bitstream_thd_$id"}   ? 1 : 0) if $caps->{thd};
				$cprefs->set('allow_bitstream_ec3',   $params->{"allow_bitstream_ec3_$id"}   ? 1 : 0) if $caps->{ec3};
				$cprefs->set('allow_bitstream_dtshd', $params->{"allow_bitstream_dtshd_$id"} ? 1 : 0) if $caps->{dtshd};
			}
			if ($caps->{mch} > 0) {
				$cprefs->set('max_channels', int($params->{"max_channels_$id"} || 0));
			}
		}
	}

	my @player_rows;
	for my $p (@capable_players) {
		my $id     = $p->id;
		my $cprefs = $prefs->client($p);
		my $caps   = Plugins::MultichannelAudio::Plugin::playerCapabilities($p);

		my $enabled     = $cprefs->get('player_enabled');
		$enabled        = 1 unless defined $enabled;
		my $allow_bs    = $cprefs->get('allow_bitstream');
		$allow_bs       = 1 unless defined $allow_bs;
		my $allow_thd   = $cprefs->get('allow_bitstream_thd');
		$allow_thd      = 1 unless defined $allow_thd;
		my $allow_ec3   = $cprefs->get('allow_bitstream_ec3');
		$allow_ec3      = 1 unless defined $allow_ec3;
		my $allow_dtshd = $cprefs->get('allow_bitstream_dtshd');
		$allow_dtshd    = 1 unless defined $allow_dtshd;
		my $max_ch      = int($cprefs->get('max_channels') || 0);

		my @cap_list;
		push @cap_list, "mch=$caps->{mch}" if $caps->{mch};
		push @cap_list, 'ec3'              if $caps->{ec3};
		push @cap_list, 'thd'              if $caps->{thd};
		push @cap_list, 'dtshd'            if $caps->{dtshd};

		push @player_rows, {
			id                    => $id,
			name                  => $p->name || $id,
			player_enabled        => $enabled,
			allow_bitstream       => $allow_bs,
			allow_bitstream_thd   => $allow_thd,
			allow_bitstream_ec3   => $allow_ec3,
			allow_bitstream_dtshd => $allow_dtshd,
			max_channels          => $max_ch,
			has_mch               => $caps->{mch} > 0 ? 1 : 0,
			has_bitstream         => ($caps->{ec3} || $caps->{thd} || $caps->{dtshd}) ? 1 : 0,
			has_thd               => $caps->{thd}   ? 1 : 0,
			has_ec3               => $caps->{ec3}   ? 1 : 0,
			has_dtshd             => $caps->{dtshd} ? 1 : 0,
			caps_summary          => join(', ', @cap_list),
		};
	}

	$params->{player_rows} = \@player_rows;

	return $class->SUPER::handler($client, $params, $callback, @args);
}

1;
