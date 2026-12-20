// Debug local-import proof entry. Built separately by
// scripts/build-rn-host-proof.mjs; the app bundle (runtime/index.js) never
// imports this file, so the proof cannot be compiled into the app by accident.
import {AppRegistry} from 'react-native';
import {RNHostProofRoot} from './src/diagnostics/RNHostProof';

AppRegistry.registerComponent('ModulaContributionRoot', () => RNHostProofRoot);
