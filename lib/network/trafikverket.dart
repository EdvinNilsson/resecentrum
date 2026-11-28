import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../utils.dart';
import 'planera_resa.dart';
import 'vehicle_positions.dart';

class Trafikverket {
  static final Dio _dio = Dio(BaseOptions(
      baseUrl: 'https://api.trafikinfo.trafikverket.se',
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 10)));

  static Future<T?> _callApi<T>(String query, T Function(Response) generator) async {
    try {
      var result = await _dio.post('/v2/data.json',
          data: '''
<REQUEST>
    <LOGIN authenticationkey="${const String.fromEnvironment('TRAFIKVERKET_KEY')}" />
    $query
</REQUEST>
''',
          options: Options(contentType: 'text/xml'));
      return generator(result);
    } catch (error, stackTrace) {
      if (kDebugMode) {
        print(error);
        print(stackTrace);
      }
      return null;
    }
  }

  static Future<Iterable<TrainAnnouncement>?> getTrainJourney(int trainNumber, DateTime start, DateTime end) async {
    return await _callApi('''
<QUERY objecttype="TrainAnnouncement" namespace="rail.trafficinfo" schemaversion="2.0" orderby="AdvertisedTimeAtLocation, ActivityType">
    <FILTER>
        <AND>
            <EQ name="AdvertisedTrainIdent" value="$trainNumber" />
            <EQ name="Advertised" value="true" />
            <GTE name="AdvertisedTimeAtLocation" value="${start.toIso8601String()}" />
            <LTE name="AdvertisedTimeAtLocation" value="${end.toIso8601String()}" />
        </AND>
    </FILTER>
    <INCLUDE>ActivityType</INCLUDE>
    <INCLUDE>LocationSignature</INCLUDE>
    <INCLUDE>AdvertisedTimeAtLocation</INCLUDE>
    <INCLUDE>EstimatedTimeAtLocation</INCLUDE>
    <INCLUDE>TrackAtLocation</INCLUDE>
    <INCLUDE>Canceled</INCLUDE>
    <INCLUDE>Booking.Description</INCLUDE>
    <INCLUDE>Deviation.Description</INCLUDE>
    <INCLUDE>OtherInformation.Description</INCLUDE>
    <INCLUDE>Service.Description</INCLUDE>
    <INCLUDE>TrainComposition.Description</INCLUDE>
    <INCLUDE>TimeAtLocation</INCLUDE>
    <INCLUDE>PlannedEstimatedTimeAtLocation</INCLUDE>
</QUERY>
''', (result) {
      return result.data['RESPONSE']['RESULT'].first['TrainAnnouncement']
          .map<TrainAnnouncement>((t) => TrainAnnouncement(t));
    });
  }

  static Future<Iterable<TrainAnnouncement>?> getTrainTrips(Set<TrainLegRef> trips) async {
    return await _callApi('''
<QUERY objecttype="TrainAnnouncement" namespace="rail.trafficinfo" schemaversion="2.0" orderby="AdvertisedTimeAtLocation">
    <FILTER>
        <AND>
            <EQ name="Advertised" value="true" />
            <NE name="TypeOfTraffic.Code" value="YNA002" />
            <OR>
                <AND>
                    <EQ name="ActivityType" value="Avgang" />
                    <OR>
                        ${trips.map((d) => '''
                        <AND>
                            <EQ name="LocationSignature" value="${d.originLocationSignature}" />
                            <EQ name="AdvertisedTimeAtLocation" value="${d.departureTime.toIso8601String()}" />
                        </AND>
                        ''').join()}
                    </OR>
                </AND>
                <AND>
                    <EQ name="ActivityType" value="Ankomst" />
                    <OR>
                        ${trips.map((d) => '''
                        <AND>
                            <EQ name="LocationSignature" value="${d.destinationLocationSignature}" />
                            <EQ name="AdvertisedTimeAtLocation" value="${d.arrivalTime.toIso8601String()}" />
                        </AND>
                        ''').join()}
                  </OR>
                </AND>
            </OR>
        </AND>
    </FILTER>
    <INCLUDE>ActivityType</INCLUDE>
    <INCLUDE>LocationSignature</INCLUDE>
    <INCLUDE>AdvertisedTimeAtLocation</INCLUDE>
    <INCLUDE>AdvertisedTrainIdent</INCLUDE>
    <INCLUDE>EstimatedTimeAtLocation</INCLUDE>
    <INCLUDE>TrackAtLocation</INCLUDE>
    <INCLUDE>Canceled</INCLUDE>
    <INCLUDE>Booking.Description</INCLUDE>
    <INCLUDE>Deviation.Description</INCLUDE>
    <INCLUDE>OtherInformation.Description</INCLUDE>
    <INCLUDE>Service.Description</INCLUDE>
    <INCLUDE>TrainComposition.Description</INCLUDE>
    <INCLUDE>TimeAtLocation</INCLUDE>
    <INCLUDE>PlannedEstimatedTimeAtLocation</INCLUDE>
</QUERY>
''', (result) {
      return result.data['RESPONSE']['RESULT'].expand<TrainAnnouncement>((r) =>
          r['TrainAnnouncement'].map<TrainAnnouncement>((t) => TrainAnnouncement(t)) as Iterable<TrainAnnouncement>);
    });
  }

  static Future<Iterable<TrainAnnouncement>?> getTrainStationBoard(
      Iterable<Departure> departureBoard, String locationSignature,
      {bool arrival = false}) async {
    var filteredBoard = departureBoard.where((d) => d.arrival == arrival && d.isTrain);
    if (filteredBoard.isEmpty) return [];
    return await _callApi('''
<QUERY objecttype="TrainAnnouncement" namespace="rail.trafficinfo" schemaversion="2.0">
    <FILTER>
        <AND>
            <EQ name="ActivityType" value="${arrival ? 'Ankomst' : 'Avgang'}" />
            <EQ name="Advertised" value="true" />
            <EQ name="LocationSignature" value="$locationSignature" />
            <NE name="TypeOfTraffic.Code" value="YNA002" />
            <OR>
                ${filteredBoard.map((d) => '''
                <EQ name="AdvertisedTimeAtLocation" value="${d.plannedTime.toIso8601String()}" />
                ''').join()}
            </OR>
        </AND>
    </FILTER>
    <INCLUDE>ActivityType</INCLUDE>
    <INCLUDE>LocationSignature</INCLUDE>
    <INCLUDE>AdvertisedTrainIdent</INCLUDE>
    <INCLUDE>AdvertisedTimeAtLocation</INCLUDE>
    <INCLUDE>EstimatedTimeAtLocation</INCLUDE>
    <INCLUDE>TrackAtLocation</INCLUDE>
    <INCLUDE>Canceled</INCLUDE>
    <INCLUDE>Deviation.Description</INCLUDE>
    <INCLUDE>PlannedEstimatedTimeAtLocation</INCLUDE>
    <INCLUDE>TimeAtLocation</INCLUDE>
    <INCLUDE>ToLocation.LocationName</INCLUDE>
    <INCLUDE>ViaToLocation.LocationName</INCLUDE>
</QUERY>
''', (result) {
      return result.data['RESPONSE']['RESULT'].first['TrainAnnouncement']
          .map<TrainAnnouncement>((t) => TrainAnnouncement(t));
    });
  }

  static Future<TrainStations?> _getAllTrainStations() async {
    return await _callApi('''
<QUERY objecttype="TrainStation" namespace="rail.infrastructure" schemaversion="1.5">
    <FILTER>
        <EQ name="Advertised" value="true" />
    </FILTER>
    <INCLUDE>LocationSignature</INCLUDE>
    <INCLUDE>AdvertisedShortLocationName</INCLUDE>
    <INCLUDE>Geometry.WGS84</INCLUDE>
</QUERY>
''', (result) {
      return TrainStations(result.data['RESPONSE']['RESULT'].first['TrainStation']);
    });
  }

  static Future<Iterable<TrafficImpact>?> getTrainStationMessage(
      String locationSignature, DateTime? start, DateTime end, String? direction) async {
    return await _callApi<Iterable<TrafficImpact>?>('''
<QUERY objecttype="OperativeEvent" namespace="ols.open" schemaversion="1" orderby="TrafficImpact.PublicMessage.ModifiedDateTime desc">
    <FILTER>
        <ELEMENTMATCH>
            <EQ name="TrafficImpact.SelectedSection.SectionLocation.Signature" value="$locationSignature" />
            <EQ name="TrafficImpact.SelectedSection.SectionLocation.Affected" value="true" />
        </ELEMENTMATCH>
        <LTE name="TrafficImpact.PublicMessage.StartDateTime" value="${end.toIso8601String()}" />
        <GTE name="TrafficImpact.PublicMessage.EndDateTime" value="${start?.toIso8601String() ?? '\$now'}" />
        ${direction != null ? '<EQ name="TrafficImpact.SelectedSection.SectionLocation.Signature" value="$direction" />' : ''}
        <EQ name="Deleted" value="false" />
        <EXISTS name="TrafficImpact.PublicMessage.Description" value="true" />
    </FILTER>
    <INCLUDE>TrafficImpact.PublicMessage.Header</INCLUDE>
    <INCLUDE>TrafficImpact.PublicMessage.Description</INCLUDE>
    <INCLUDE>TrafficImpact.SelectedSection.OperatingLevel</INCLUDE>
    <INCLUDE>TrafficImpact.SelectedSection.SectionLocation.Signature</INCLUDE>
    <INCLUDE>TrafficImpact.SelectedSection.SectionLocation.Affected</INCLUDE>
</QUERY>
''', (result) {
      return result.data['RESPONSE']['RESULT'][0]['OperativeEvent']
          .expand<TrafficImpact>((event) => (event['TrafficImpact'] as Iterable<dynamic>)
              .map((t) => TrafficImpact.isValid(t, [locationSignature])
                  ? TrafficImpact.fromStation(t, locationSignature)
                  : null)
              .nonNulls)
          .toSet();
    });
  }

  static Future<Iterable<TrafficImpact>?> getTrainMessage(
      Iterable<String> locationSignatures, DateTime start, DateTime end) async {
    return await _callApi<Iterable<TrafficImpact>?>('''
<QUERY objecttype="OperativeEvent" namespace="ols.open" schemaversion="1" orderby="TrafficImpact.PublicMessage.ModifiedDateTime desc">
    <FILTER>
        <OR>
            ${locationSignatures.map((l) => '''
            <ELEMENTMATCH>
                <EQ name="TrafficImpact.SelectedSection.SectionLocation.Signature" value="$l" />
                <EQ name="TrafficImpact.SelectedSection.SectionLocation.Affected" value="true" />
            </ELEMENTMATCH>
            ''').join()}
        </OR>
        <LTE name="TrafficImpact.PublicMessage.StartDateTime" value="${end.toIso8601String()}" />
        <GTE name="TrafficImpact.PublicMessage.EndDateTime" value="${start.toIso8601String()}" />
        <EQ name="Deleted" value="false" />
        <EXISTS name="TrafficImpact.PublicMessage.Description" value="true" />
    </FILTER>
    <INCLUDE>TrafficImpact.PublicMessage.Header</INCLUDE>
    <INCLUDE>TrafficImpact.PublicMessage.Description</INCLUDE>
    <INCLUDE>TrafficImpact.SelectedSection.OperatingLevel</INCLUDE>
    <INCLUDE>TrafficImpact.SelectedSection.SectionLocation.Signature</INCLUDE>
    <INCLUDE>TrafficImpact.SelectedSection.SectionLocation.Affected</INCLUDE>
</QUERY>
''', (result) {
      return result.data['RESPONSE']['RESULT'][0]['OperativeEvent']
          .expand<TrafficImpact>((event) => (event['TrafficImpact'] as Iterable<dynamic>)
              .map((t) =>
                  TrafficImpact.isValid(t, locationSignatures) ? TrafficImpact.fromTrain(t, locationSignatures) : null)
              .nonNulls)
          .toSet();
    });
  }

  static Future<Iterable<TrainAnnouncement>?> getLateTrains(String locationSignature, DateTime? dateTime) async {
    bool now = dateTime == null;
    dateTime ??= DateTime.now();
    return await _callApi('''
<QUERY objecttype="TrainAnnouncement" namespace="rail.trafficinfo" schemaversion="2.0" orderby="AdvertisedTimeAtLocation">
    <FILTER>
        <AND>
            <EQ name="LocationSignature" value="$locationSignature" />
            <NE name="TypeOfTraffic.Code" value="YNA002" />
            <AND>
                <LT name="AdvertisedTimeAtLocation" value="${dateTime.toIso8601String()}" />
                <EQ name='Advertised' value='true'/>
                <OR>
                    <GTE name="EstimatedTimeAtLocation" value="${dateTime.toIso8601String()}" />
                    ${!now ? '' : '''
                    <AND>
                        <EXISTS name="TimeAtLocation" value="false" />
                        <OR>
                            <GTE name="AdvertisedTimeAtLocation" value="${dateTime.subtract(const Duration(hours: 1))}" />
                            <GTE name="EstimatedTimeAtLocation" value="${dateTime.subtract(const Duration(hours: 1))}" />
                            <AND>
                                <GTE name="AdvertisedTimeAtLocation" value="${dateTime.subtract(const Duration(hours: 12))}" />
                                <IN name="Deviation.Code" value="ANA088" />
                            </AND>
                        </OR>
                        <EQ name="Canceled" value="false" />
                    </AND>
                    '''}
                </OR>
            </AND>
        </AND>
    </FILTER>
    <INCLUDE>ActivityType</INCLUDE>
    <INCLUDE>AdvertisedTrainIdent</INCLUDE>
    <INCLUDE>AdvertisedTimeAtLocation</INCLUDE>
    <INCLUDE>EstimatedTimeAtLocation</INCLUDE>
    <INCLUDE>TrackAtLocation</INCLUDE>
    <INCLUDE>Canceled</INCLUDE>
    <INCLUDE>Deviation.Description</INCLUDE>
    <INCLUDE>PlannedEstimatedTimeAtLocation</INCLUDE>
    <INCLUDE>TimeAtLocation</INCLUDE>
    <INCLUDE>LocationSignature</INCLUDE>
</QUERY>
''', (result) {
      return result.data['RESPONSE']['RESULT'].first['TrainAnnouncement']
          .map<TrainAnnouncement>((t) => TrainAnnouncement(t));
    });
  }

  static Future<TrainPositions?> getTrainPositions(Iterable<TrainPositionRef> trains) async {
    return await _callApi('''
<QUERY sseurl="true" namespace="järnväg.trafikinfo" objecttype="TrainPosition" schemaversion="1.1" orderby="Status.Active">
    <FILTER>
        <OR>
            ${trains.map((train) => '<EQ name="Train.AdvertisedTrainNumber" value="${train.trainNumber}" />').join()}
        </OR>
        <GTE name="TimeStamp" value="${DateTime.now().subtract(const Duration(hours: 12))}" />
    </FILTER>
    <INCLUDE>Position.WGS84</INCLUDE>
    <INCLUDE>TimeStamp</INCLUDE>
    <INCLUDE>Status.Active</INCLUDE>
    <INCLUDE>Speed</INCLUDE>
    <INCLUDE>Train.AdvertisedTrainNumber</INCLUDE>
</QUERY>
''', (response) {
      var result = response.data['RESPONSE']['RESULT'][0];
      var trainPositions = result['TrainPosition'].map<TrainPosition>((t) => TrainPosition(t, trains));
      var sseUrl = result['INFO']['SSEURL'];
      return TrainPositions(trainPositions, sseUrl, trains);
    });
  }
}

class TrainAnnouncement {
  late String activityType;
  late DateTime advertisedTimeAtLocation;
  late DateTime? estimatedTimeAtLocation;
  late String? trackAtLocation;
  late bool canceled;
  late Iterable<String> booking;
  late Iterable<String> deviation;
  late Iterable<String> otherInformation;
  late Iterable<String> service;
  late Iterable<String> trainComposition;
  late DateTime? timeAtLocation;
  late DateTime? plannedEstimatedTimeAtLocation;
  late int advertisedTrainIdent;
  late String locationSignature;
  late String? toLocationSignature;
  late Iterable<String> viaToLocationSignatures;

  bool get isArrival => activityType == 'Ankomst';

  bool get isDeparture => activityType == 'Avgang';

  TrainAnnouncement(dynamic data) {
    activityType = data['ActivityType'] ?? '';
    advertisedTimeAtLocation = DateTime.parse(data['AdvertisedTimeAtLocation']).toLocal();
    estimatedTimeAtLocation = DateTime.tryParse(data['EstimatedTimeAtLocation'] ?? '')?.toLocal();
    trackAtLocation = data['TrackAtLocation'];
    canceled = data['Canceled'];
    booking = data['Booking']?.map((d) => d['Description']).cast<String>() ?? [];
    deviation = data['Deviation']?.map((d) => d['Description']).cast<String>() ?? [];
    otherInformation = data['OtherInformation']?.map((d) => d['Description']).cast<String>() ?? [];
    service = data['Service']?.map((d) => d['Description']).cast<String>() ?? [];
    trainComposition = data['TrainComposition']?.map((d) => d['Description']).cast<String>() ?? [];
    timeAtLocation = DateTime.tryParse(data['TimeAtLocation'] ?? '')?.toLocal();
    plannedEstimatedTimeAtLocation = DateTime.tryParse(data['PlannedEstimatedTimeAtLocation'] ?? '')?.toLocal();
    advertisedTrainIdent = int.tryParse(data['AdvertisedTrainIdent'] ?? '') ?? 0;
    locationSignature = data['LocationSignature'] ?? '';
    toLocationSignature = data.containsKey('ToLocation') ? data['ToLocation'][0]['LocationName'] : null;
    viaToLocationSignatures = data['ViaToLocation']?.map((loc) => loc['LocationName']).cast<String>() ?? [];
  }

  int matchScore(Departure departure, TrainStations trainStations) {
    int score = -1;

    var directionDetails = departure.serviceJourney.directionDetails;
    var locationSignatures = {
      departure.serviceJourney.direction,
      directionDetails?.shortDirection,
      directionDetails?.via
    }.nonNulls.toSet().map((name) => trainStations.locationSignatureByName(name)).toSet();

    if (locationSignatures.isNotEmpty) {
      if (locationSignatures.contains(toLocationSignature)) score += 7;
      for (var viaToLocationSignature in viaToLocationSignatures) {
        if (locationSignatures.contains(viaToLocationSignature)) score += 3;
      }
    }

    if (departure.serviceJourney.line.transportSubMode != TransportSubMode.vasttagen &&
        int.tryParse(departure.serviceJourney.line.designation) == advertisedTrainIdent) {
      score += 13;
    }

    if (departure.stopPoint.plannedPlatform == trackAtLocation) score += 1;

    return score;
  }
}

class TrainPositionRef {
  String serviceJourneyGid;
  int trainNumber;

  TrainPositionRef(this.serviceJourneyGid, this.trainNumber);
}

class TrainPosition extends VehiclePosition {
  late bool active;
  late int advertisedTrainNumber;

  TrainPosition(dynamic data, Iterable<TrainPositionRef> trains) {
    String positionString = data['Position']['WGS84'];
    var splits = positionString.substring(7, positionString.length - 1).split(' ');
    position = LatLng(double.parse(splits[1]), double.parse(splits[0]));
    speed = data['Speed']?.toDouble();
    updatedAt = DateTime.parse(data['TimeStamp']).toLocal();
    active = data['Status']['Active'];
    advertisedTrainNumber = int.parse(data['Train']['AdvertisedTrainNumber']);
    journeyId = trains.firstWhere((train) => train.trainNumber == advertisedTrainNumber).serviceJourneyGid;
  }
}

class TrainPositions {
  final Iterable<TrainPosition> initial;
  final String _sseUrl;
  final Iterable<TrainPositionRef> _trainRefs;

  Future<Stream<Iterable<TrainPosition>>?> getStream() async {
    Response<ResponseBody> response = await Dio().get(
      _sseUrl,
      options: Options(
        contentType: 'text/xml',
        headers: {'Accept': 'text/event-stream'},
        responseType: ResponseType.stream,
      ),
    );

    return response.data?.stream
        .transform(StreamTransformer.fromBind(utf8.decoder.bind))
        .transform(const LineSplitter())
        .transform(StreamTransformer.fromHandlers(
      handleData: (data, sink) {
        if (!data.startsWith('data: ')) return;
        var json = jsonDecode(data.substring(6));
        var trainPositions =
            json['RESPONSE']['RESULT'][0]['TrainPosition'].map<TrainPosition>((t) => TrainPosition(t, _trainRefs));
        sink.add(trainPositions);
      },
    ));
  }

  TrainPositions(this.initial, this._sseUrl, this._trainRefs);
}

class TrafficImpact implements TS {
  late String? header;
  late String description;
  Severity severity = Severity.normal;
  Map<String, Severity> severities = {};

  TrafficImpact.fromStation(dynamic data, String locationSignature) {
    _setPublicMessage(data);

    var operatingLevel = (data['SelectedSection'] as List?)
        ?.where(
            (sec) => (sec['SectionLocation'] as List?)?.any((loc) => loc['Signature'] == locationSignature) ?? false)
        .map((sec) => sec['OperatingLevel'])
        .whereType<int>()
        .maxOrNull;
    if (operatingLevel != null) severity = _getSeverity(operatingLevel);
  }

  TrafficImpact.fromTrain(dynamic data, Iterable<String> locationSignatures) {
    _setPublicMessage(data);
    var sections = data['SelectedSection'] ?? [];
    for (var section in sections) {
      var operatingLevel = section['OperatingLevel'];
      if (operatingLevel == null) continue;
      for (var location in section['SectionLocation'] ?? []) {
        var affected = location['Affected'] ?? false;
        if (!affected) continue;
        var signature = location['Signature'];
        if (signature == null) continue;
        severities[signature] = [_getSeverity(operatingLevel), severities[signature]].nonNulls.max;
      }
    }
    severity = locationSignatures.map((sig) => severities[sig]).nonNulls.maxOrNull ?? severity;
  }

  static bool isValid(dynamic data, Iterable<String> locationSignatures) {
    var hasDescription = data['PublicMessage']?['Description'] != null;
    var affectingThisSection = (data['SelectedSection'] as List?)?.any((sec) =>
            (sec['SectionLocation'] as List?)
                ?.any((loc) => loc['Affected'] == true && locationSignatures.contains(loc['Signature'])) ??
            false) ??
        false;
    return hasDescription && affectingThisSection;
  }

  void _setPublicMessage(dynamic data) {
    var publicMessage = data['PublicMessage'];
    header = publicMessage['Header'];
    description = publicMessage['Description'];
  }

  Severity _getSeverity(int operatingLevel) => switch (operatingLevel) {
        1 => Severity.low,
        4 => Severity.high,
        _ => Severity.normal,
      };

  @override
  Widget display(BuildContext context, {bool boldTitle = false, bool showAffectedStop = false}) {
    var splitIdx = this.description.split('\n').first.indexOf(RegExp(r':\s'));
    var header =
        [this.header?.trim(), if (splitIdx != -1) this.description.substring(0, splitIdx).trim()].nonNulls.join(' ');
    var description = this.description.substring(splitIdx + 1).trim();

    return Padding(
      padding: const EdgeInsets.all(5),
      child: Row(
        children: [
          getNoteIcon(severity),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              children: [
                Align(
                    alignment: Alignment.centerLeft,
                    child: Text(header, style: boldTitle ? const TextStyle(fontWeight: FontWeight.bold) : null)),
                const SizedBox(height: 5),
                Align(
                    alignment: Alignment.centerLeft,
                    child: Text(description,
                        style: TextStyle(color: Theme.of(context).hintColor), textAlign: TextAlign.left)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TrafficImpact &&
          runtimeType == other.runtimeType &&
          header == other.header &&
          description == other.description &&
          severity == other.severity;

  @override
  int get hashCode => Object.hash(header, description, severity);
}

class TrainLegRef {
  String originLocationSignature;
  String destinationLocationSignature;
  DateTime departureTime;
  DateTime arrivalTime;

  TrainLegRef(this.originLocationSignature, this.destinationLocationSignature, this.departureTime, this.arrivalTime);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TrainLegRef &&
          runtimeType == other.runtimeType &&
          originLocationSignature == other.originLocationSignature &&
          destinationLocationSignature == other.destinationLocationSignature &&
          departureTime == other.departureTime &&
          arrivalTime == other.arrivalTime;

  @override
  int get hashCode =>
      originLocationSignature.hashCode ^
      destinationLocationSignature.hashCode ^
      departureTime.hashCode ^
      arrivalTime.hashCode;
}

class TrainStationEntry {
  late String locationSignature;
  late String name;
  late LatLng position;

  TrainStationEntry(Json data) {
    locationSignature = data['LocationSignature'];
    name = data['AdvertisedShortLocationName'];
    String geometryString = data['Geometry']['WGS84'];
    var splits = geometryString.substring(7, geometryString.length - 1).split(' ');
    position = LatLng(double.parse(splits[1]), double.parse(splits[0]));
  }
}

class TrainStations {
  late List<TrainStationEntry> _stations;
  final Map<String, String> _locationSignatureFromName = {};
  static TrainStations? _trainStations;

  static Future<TrainStations?> get() async {
    _trainStations ??= await Trafikverket._getAllTrainStations();
    return _trainStations;
  }

  TrainStations(dynamic data) {
    _stations = data.map<TrainStationEntry>((t) => TrainStationEntry(t)).toList(growable: false);
    for (var station in _stations) {
      _locationSignatureFromName[station.name] = station.locationSignature;
    }
  }

  String locationSignatureByLocation(LatLng point) => _stations.reduce((closest, current) {
        var distToClosest = distanceBetween(closest.position, point);
        var distToCurrent = distanceBetween(current.position, point);
        return distToCurrent < distToClosest ? current : closest;
      }).locationSignature;

  String locationSignatureByName(String name) =>
      _locationSignatureFromName[name] ??
      _stations
          .reduce((closest, current) =>
              _levenshtein(name, closest.name) < _levenshtein(name, current.name) ? closest : current)
          .locationSignature;

  int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;

    List<int> v0 = List<int>.generate(b.length + 1, (i) => i);
    List<int> v1 = List<int>.filled(b.length + 1, 0);

    for (int i = 0; i < a.length; i++) {
      v1[0] = i + 1;
      for (int j = 0; j < b.length; j++) {
        int cost = (a[i] == b[j]) ? 0 : 1;
        v1[j + 1] = min(v1[j] + 1, min(v0[j + 1] + 1, v0[j] + cost));
      }
      for (int j = 0; j <= b.length; j++) {
        v0[j] = v1[j];
      }
    }
    return v1[b.length];
  }
}
