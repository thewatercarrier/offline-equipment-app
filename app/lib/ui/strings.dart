/// Human-readable descriptions of the codes, and display names (UI only).
library;

import 'package:equipment_sync/equipment_sync.dart';

const codeDescriptions = <String, String>{
  Code.notFound: 'This equipment, user, supply or device is not defined.',
  Code.invalidValue: 'Quantity must be a whole number of 1 or more.',
  Code.timeBackwards: 'Time cannot go backwards.',
  Code.alreadyOnLoan: 'This equipment is already on loan to someone else.',
  Code.limitExceeded: 'This user has reached their checkout limit.',
  Code.notOnLoan: 'This equipment is not on loan, so there is nothing to return.',
  Code.insufficientStock: 'There is not enough of this supply in stock.',
  Code.invalidQr: 'The QR code could not be read or its check digits are wrong.',
  Code.deviceOff: 'The app is closed.',
  Code.appTerminated:
      'The app closed while saving. The operation was not saved.',
  Code.retryTooEarly: 'Cannot retry before the wait time is over.',
  Code.noConnection: 'Could not reach the server.',
  Code.lowBattery: 'Sync was postponed because the battery is low.',
  Code.responseLost:
      'The server got the request but the response was lost. The operations will be sent again.',
};

String describeCode(String code) => codeDescriptions[code] ?? code;

const typeNames = <String, String>{
  OpType.checkout: 'Checkout',
  OpType.returnItem: 'Return',
  OpType.consume: 'Use',
  OpType.restock: 'Restock',
};

const networkNames = <String, String>{
  Network.wifi: 'Wi-Fi',
  Network.mobile: 'Mobile',
  Network.none: 'No connection',
};
